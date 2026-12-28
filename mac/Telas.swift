import SwiftUI

// Paleta tirada do ícone: do azul-claro ao azul-royal, com barras brancas.
extension Color {
    init(hex: UInt) {
        self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255,
                  blue: Double(hex & 255) / 255)
    }
    static let claro = Color(hex: 0x5CBDFA)
    static let royal = Color(hex: 0x2F63EA)
    static let fundo = Color(hex: 0xF3F7FE)
    static let tinta = Color(hex: 0x14264F)
    static let suave = Color(hex: 0x5A6C94)
    static let borda = Color(hex: 0xDCE6F8)
    static let alerta = Color(hex: 0xC4304A)
}

let brasil = Locale(identifier: "pt_BR")
let degrade = LinearGradient(colors: [.claro, .royal], startPoint: .topLeading, endPoint: .bottomTrailing)

func fonte(_ t: CGFloat, _ p: Font.Weight = .regular) -> Font { .system(size: t, weight: p, design: .rounded) }

// MARK: - Barras do ícone

struct Marca: View {
    static let alturas: [CGFloat] = [0.22, 0.52, 0.86, 1, 0.62, 0.36, 0.18]
    var fracao = 1.0
    var respira = false

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !respira)) { t in
            GeometryReader { g in
                let n = Self.alturas.count
                let l = g.size.width / (CGFloat(n) * 1.9 - 0.9)
                HStack(spacing: l * 0.9) {
                    ForEach(0..<n, id: \.self) { i in
                        let onda = respira ? sin(t.date.timeIntervalSinceReferenceDate * 2.4 - Double(i) * 0.7) : 0
                        Capsule()
                            .fill(.white.opacity(Double(i) < fracao * Double(n) ? 1 : 0.32))
                            .frame(width: l, height: max(l, g.size.height * Self.alturas[i] * (1 + 0.07 * onda)))
                    }
                }
                .frame(width: g.size.width, height: g.size.height)
            }
        }
        .accessibilityHidden(true)
    }
}

struct Barra: View {
    var fracao: Double
    var trilho: Color
    var cheia: Color

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(trilho)
                Capsule().fill(cheia).frame(width: max(g.size.height, g.size.width * min(1, fracao)))
            }
        }
        .frame(height: 10)
        .animation(.easeOut(duration: 0.4), value: fracao)
        .accessibilityElement()
        .accessibilityLabel("Progresso")
        .accessibilityValue("\(Int(fracao * 100))%")
    }
}

struct Botao: ButtonStyle {
    enum Tipo { case cheio, claro, branco }
    var tipo = Tipo.claro
    @Environment(\.isEnabled) private var ligado

    func makeBody(configuration c: Configuration) -> some View {
        c.label
            .font(fonte(14, .semibold))
            .lineLimit(1)
            .padding(.horizontal, 18)
            .frame(height: 40)
            .foregroundColor(tipo == .cheio ? .white : tipo == .branco ? .royal : .tinta)
            .background(Capsule().fill(tipo == .cheio ? Color.royal : .white))
            .overlay(Capsule().strokeBorder(tipo == .claro ? Color.borda : .clear))
            .opacity(ligado ? (c.isPressed ? 0.75 : 1) : 0.45)
            .contentShape(Capsule())
    }
}

// MARK: - Entrada (instalação)

struct TelaInstalar: View {
    @ObservedObject var inst: Instalador

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            Marca(fracao: inst.fase == .instalando ? inst.fracao : 1, respira: inst.fase == .instalando)
                .frame(width: 190, height: 150)
            Text("Meu Clonador").font(fonte(34, .bold)).padding(.top, 30)
            VStack(spacing: 0) { conteudo }.frame(width: 440, height: 170, alignment: .top).padding(.top, 10)
            Spacer()
        }
        .foregroundColor(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(degrade)
    }

    @ViewBuilder var conteudo: some View {
        switch inst.fase {
        case .precisa:
            let falta = inst.livreGB < inst.faltaGB + 0.8
            Text("Fale do seu jeito e ouça na voz que você escolher.")
                .font(fonte(16))
            Button(inst.faltaGB < 0.8 ? "Atualizar" : "Baixar e instalar") { inst.comecar() }
                .buttonStyle(Botao(tipo: .branco)).keyboardShortcut(.defaultAction)
                .disabled(falta).padding(.top, 26)
            Text(falta
                ? String(format: "Faltou espaço: libere %.1f GB no Mac e abra o app de novo.", locale: brasil,
                         inst.faltaGB + 0.8 - inst.livreGB)
                : inst.faltaGB < 0.8 ? "Quase tudo já está no seu Mac. Falta pouco para baixar."
                : String(format: "Vai baixar cerca de %.1f GB. Você tem %.0f GB livres.", locale: brasil,
                         inst.faltaGB, inst.livreGB))
                .font(fonte(13)).padding(.top, 14)
        case .instalando, .pronto:
            Text(inst.texto).font(fonte(16))
            Barra(fracao: inst.fracao, trilho: .white.opacity(0.3), cheia: .white).padding(.top, 26)
            Text("\(Int(inst.fracao * 100))%").font(fonte(22, .bold)).monospacedDigit().padding(.top, 12)
            Text("Só acontece uma vez. Deixe o app aberto.").font(fonte(13)).padding(.top, 6)
        case .erro(let motivo):
            Text(motivo).font(fonte(16)).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                Button("Tentar de novo") { inst.comecar() }
                    .buttonStyle(Botao(tipo: .branco)).keyboardShortcut(.defaultAction)
                Button("Ver detalhes") { inst.abrirDetalhes() }
                    .buttonStyle(.plain).font(fonte(14, .semibold)).padding(.horizontal, 10)
            }
            .padding(.top, 24)
            Text("O que já baixou fica guardado.").font(fonte(13)).padding(.top, 14)
        }
    }
}

// MARK: - Onda

struct Onda: View {
    var alturas: [CGFloat]
    var ate: Double = 1

    var body: some View {
        Canvas { ctx, tam in
            let passo: CGFloat = 8, larg: CGFloat = 4.5
            let n = max(1, Int(tam.width / passo))
            for i in 0..<n {
                let a: CGFloat
                if alturas.isEmpty { a = 0 } else {
                    a = alturas[min(alturas.count - 1, i * alturas.count / n)]
                }
                let h = max(larg, a * tam.height)
                let r = CGRect(x: CGFloat(i) * passo, y: (tam.height - h) / 2, width: larg, height: h)
                let acesa = !alturas.isEmpty && Double(i) < ate * Double(n)
                ctx.fill(Path(roundedRect: r, cornerRadius: larg / 2), with: .color(.white.opacity(acesa ? 1 : 0.35)))
            }
        }
        .accessibilityHidden(true)
    }
}

struct Trilha<Extra: View>: View {
    var titulo: String
    var tempo: String
    var alturas: [CGFloat]
    var ate: Double
    var tocando: Bool
    var pode: Bool
    var tocar: () -> Void
    @ViewBuilder var extra: Extra

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(titulo).font(fonte(16, .semibold)).lineLimit(1)
                Spacer()
                Text(tempo).font(fonte(14, .medium)).monospacedDigit()
                extra
            }
            .frame(height: 30)
            HStack(spacing: 18) {
                Button(action: tocar) {
                    Image(systemName: tocando ? "stop.fill" : "play.fill")
                        .font(.system(size: 18, weight: .bold)).foregroundColor(.royal)
                        .offset(x: tocando ? 0 : 1.5)
                        .frame(width: 48, height: 48).background(Circle().fill(.white))
                }
                .buttonStyle(.plain).disabled(!pode).opacity(pode ? 1 : 0.45)
                .accessibilityLabel(tocando ? "Parar" : "Ouvir \(titulo)")
                Onda(alturas: alturas, ate: ate)
            }
        }
        .foregroundColor(.white)
        .padding(.horizontal, 24).padding(.vertical, 16)
    }
}

// MARK: - Nome de voz ou pasta

enum Folha: Identifiable {
    case novaVoz, novaPasta(mover: String?), renomearVoz(String), renomearPasta(String)
    var id: String { "\(self)" }
}

struct FolhaNome: View {
    @ObservedObject var e: Estudio
    let folha: Folha
    let novos: [URL]
    @Environment(\.dismiss) private var fechar
    @State private var nome: String
    @State private var pasta = ""
    @State private var problema: String?

    init(e: Estudio, folha: Folha, novos: [URL] = []) {
        self.e = e
        self.folha = folha
        self.novos = novos
        switch folha {
        case .renomearVoz(let v): _nome = State(initialValue: Estudio.nomeCurto(v))
        case .renomearPasta(let p): _nome = State(initialValue: p)
        default: _nome = State(initialValue: "")
        }
    }

    private var textos: (titulo: String, exemplo: String, botao: String) {
        switch folha {
        case .novaVoz: return ("Nome da voz", "Ex.: Narradora", "Salvar voz")
        case .novaPasta: return ("Nova pasta", "Ex.: Personagens", "Criar pasta")
        case .renomearVoz: return ("Renomear voz", "Nome da voz", "Renomear")
        case .renomearPasta: return ("Renomear pasta", "Nome da pasta", "Renomear")
        }
    }

    private func salvar() {
        do {
            switch folha {
            case .novaVoz: try e.salvarVoz(nome, novos, pasta: pasta.isEmpty ? nil : pasta)
            case .novaPasta(let voz):
                let p = try e.criarPasta(nome)
                if let v = voz { try e.moverVoz(v, para: p) }
            case .renomearVoz(let v): try e.renomearVoz(v, nome)
            case .renomearPasta(let p): try e.renomearPasta(p, nome)
            }
            fechar()
        } catch { problema = error.localizedDescription }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(textos.titulo).font(fonte(20, .bold))
            if case .novaVoz = folha {
                Text(novos.count == 1 ? "1 áudio escolhido." : "\(novos.count) áudios escolhidos.")
                    .font(fonte(14)).foregroundColor(.suave)
            }
            TextField(textos.exemplo, text: $nome).textFieldStyle(.roundedBorder).font(fonte(15))
            if case .novaVoz = folha {
                if !e.pastas.isEmpty {
                    Picker("Pasta", selection: $pasta) {
                        Text("Nenhuma").tag("")
                        ForEach(e.pastas, id: \.self) { Text($0).tag($0) }
                    }
                    .font(fonte(14))
                }
                Text("Repita o nome de uma voz que já existe para somar os áudios a ela.")
                    .font(fonte(12)).foregroundColor(.suave)
            }
            if let p = problema {
                Text(p).font(fonte(13, .medium)).foregroundColor(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancelar") { fechar() }.buttonStyle(Botao()).keyboardShortcut(.cancelAction)
                Button(textos.botao) { salvar() }
                    .buttonStyle(Botao(tipo: .cheio)).keyboardShortcut(.defaultAction)
                    .disabled(nome.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.top, 6)
        }
        .padding(24).frame(width: 400).background(Color.white).foregroundColor(.tinta)
    }
}

// MARK: - Estúdio

struct TelaEstudio: View {
    @ObservedObject var e: Estudio
    @State private var ajustes: Bool
    @State private var novos: [URL] = []
    @State private var folha: Folha?
    @State private var fechadas = Set(UserDefaults.standard.stringArray(forKey: "pastasFechadas") ?? [])
    @State private var apagar: String?

    init(e: Estudio, ajustes: Bool = false) {
        self.e = e
        _ajustes = State(initialValue: ajustes)
    }

    var body: some View {
        HStack(spacing: 0) {
            lateral
            VStack(spacing: 12) {
                painel
                emocoes
                controles
                if ajustes { painelAjustes }
                rodape
            }
            .padding(.horizontal, 24).padding(.top, 34).padding(.bottom, 16)
        }
        .background(Color.fundo)
        .foregroundColor(.tinta)
        .sheet(item: $folha) { FolhaNome(e: e, folha: $0, novos: novos) }
        .alert("Apagar a voz \(Estudio.nomeCurto(apagar ?? ""))?", isPresented: Binding(get: { apagar != nil },
                                                                     set: { if !$0 { apagar = nil } })) {
            Button("Mover para o Lixo", role: .destructive) { if let v = apagar { e.apagarVoz(v) } }
            Button("Cancelar", role: .cancel) {}
        }
    }

    // MARK: vozes

    var lateral: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Vozes").font(fonte(22, .bold))
                Spacer()
                Button { folha = .novaPasta(mover: nil) } label: {
                    Image(systemName: "folder.badge.plus").font(.system(size: 16, weight: .medium))
                        .foregroundColor(.royal).frame(width: 32, height: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("Nova pasta").accessibilityLabel("Nova pasta")
            }
            .padding(.leading, 10).padding(.trailing, 4).padding(.bottom, 8)
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(e.pastas, id: \.self) { p in
                        linhaPasta(p)
                        if !fechadas.contains(p) {
                            let dentro = e.vozes.filter { Estudio.pastaDe($0) == p }
                            ForEach(dentro, id: \.self) { linhaVoz($0).padding(.leading, 16) }
                            if dentro.isEmpty {
                                Text("Pasta vazia").font(fonte(13)).foregroundColor(.suave)
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 34).padding(.bottom, 4)
                            }
                        }
                    }
                    ForEach(e.vozes.filter { Estudio.pastaDe($0) == nil }, id: \.self) { linhaVoz($0) }
                    if e.vozes.isEmpty {
                        Text("Nenhuma voz ainda. Adicione um ou mais áudios limpos, só com a pessoa falando.")
                            .font(fonte(13)).foregroundColor(.suave).padding(10)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Button {
                novos = escolherAudios(varios: true, "Escolha os áudios da voz. Pode ser mais de um.")
                if !novos.isEmpty { folha = .novaVoz }
            } label: { Text("Adicionar voz").frame(maxWidth: .infinity) }
                .buttonStyle(Botao(tipo: e.vozes.isEmpty ? .cheio : .claro))
        }
        .padding(.horizontal, 14).padding(.top, 46).padding(.bottom, 18)
        .frame(width: 214)
        .background(Color.white)
        .overlay(Rectangle().fill(Color.borda).frame(width: 1), alignment: .trailing)
    }

    func linhaVoz(_ v: String) -> some View {
        let ativa = v == e.voz
        return HStack(spacing: 0) {
            Button { e.voz = v } label: {
                Text(Estudio.nomeCurto(v)).font(fonte(15, ativa ? .semibold : .regular)).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 12).frame(height: 38)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(ativa ? .isSelected : [])
            if ativa { mais("Opções da voz") { opcoesVoz(v) } }
        }
        .foregroundColor(ativa ? .white : .tinta)
        .background(RoundedRectangle(cornerRadius: 11).fill(ativa ? Color.royal : .clear))
        .contextMenu { opcoesVoz(v) }
    }

    func linhaPasta(_ p: String) -> some View {
        HStack(spacing: 0) {
            Button {
                if fechadas.contains(p) { fechadas.remove(p) } else { fechadas.insert(p) }
                UserDefaults.standard.set(Array(fechadas), forKey: "pastasFechadas")
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                        .rotationEffect(.degrees(fechadas.contains(p) ? 0 : 90)).foregroundColor(.suave)
                    Image(systemName: "folder.fill").font(.system(size: 13)).foregroundColor(.claro)
                    Text(p).font(fonte(14, .semibold)).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.leading, 10).frame(height: 36).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Pasta \(p), \(fechadas.contains(p) ? "fechada" : "aberta")")
            mais("Opções da pasta") { opcoesPasta(p) }
        }
        .contextMenu { opcoesPasta(p) }
    }

    /// Os três pontinhos ficam desenhados por baixo; o menu do sistema, invisível, por cima.
    func mais<C: View>(_ nome: String, @ViewBuilder _ itens: @escaping () -> C) -> some View {
        Image(systemName: "ellipsis").font(.system(size: 13, weight: .bold))
            .frame(width: 32, height: 34)
            .overlay(Menu(content: itens) { Text(" ").frame(width: 32, height: 34) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).opacity(0.02)
                .accessibilityLabel(nome))
            .help(nome)
    }

    @ViewBuilder func opcoesVoz(_ v: String) -> some View {
        Group {
            Button("Renomear…") { folha = .renomearVoz(v) }
            Menu("Mover para") {
                if Estudio.pastaDe(v) != nil { Button("Fora das pastas") { tentar { try e.moverVoz(v, para: nil) } } }
                ForEach(e.pastas.filter { $0 != Estudio.pastaDe(v) }, id: \.self) { p in
                    Button(p) { tentar { try e.moverVoz(v, para: p) } }
                }
                Divider()
                Button("Nova pasta…") { folha = .novaPasta(mover: v) }
            }
            Divider()
            Button("Apagar voz…") { apagar = v }
        }
        .disabled(e.convertendo)
    }

    @ViewBuilder func opcoesPasta(_ p: String) -> some View {
        Group {
            Button("Renomear…") { folha = .renomearPasta(p) }
            Button("Desfazer pasta (mantém as vozes)") { tentar { try e.desfazerPasta(p) } }
        }
        .disabled(e.convertendo)
    }

    private func tentar(_ acao: () throws -> Void) {
        do { try acao(); e.aviso = nil } catch { e.aviso = .init(texto: error.localizedDescription, erro: true) }
    }

    // MARK: painel azul

    var painel: some View {
        VStack(spacing: 0) {
            Trilha(titulo: "Sua interpretação",
                   tempo: e.gravando ? relogio(e.tempoGravado) : e.sua.map { relogio($0.duracao) } ?? "",
                   alturas: e.gravando ? aoVivo : e.sua?.picos ?? [],
                   ate: e.tocando == .sua ? e.posicao : 1,
                   tocando: e.tocando == .sua, pode: e.sua != nil && !e.gravando,
                   tocar: { e.tocar(.sua) }) { EmptyView() }
            Rectangle().fill(.white.opacity(0.22)).frame(height: 1).padding(.horizontal, 24)
            Trilha(titulo: (e.clone != nil || e.convertendo ? e.vozDoClone : e.voz).map { "Na voz de \(Estudio.nomeCurto($0))" } ?? "Voz clonada",
                   tempo: e.clone.map { relogio($0.duracao) } ?? "",
                   alturas: e.clone?.picos ?? (e.convertendo ? e.sua?.picos ?? [] : []),
                   ate: e.convertendo ? e.fracao : e.tocando == .clone ? e.posicao : 1,
                   tocando: e.tocando == .clone, pode: e.clone != nil,
                   tocar: { e.tocar(.clone) }) {
                if e.clone != nil {
                    Button("Salvar áudio") { e.salvarClone() }
                        .buttonStyle(.plain).font(fonte(13, .semibold)).foregroundColor(.royal)
                        .padding(.horizontal, 14).frame(height: 30).background(Capsule().fill(.white))
                        .padding(.leading, 8)
                }
            }
        }
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(degrade))
    }

    /// Últimos níveis do microfone, entrando pela direita.
    var aoVivo: [CGFloat] {
        let n = 70, u = e.niveis.suffix(n)
        return Array(repeating: 0, count: n - u.count) + u
    }

    // MARK: emoções

    var emocoes: some View {
        HStack(spacing: 6) {
            ForEach(Estudio.climas, id: \.0) { chave, nome in
                let ativo = e.clima == chave
                Button { e.clima = chave } label: {
                    Text(nome).font(fonte(13, ativo ? .semibold : .medium)).lineLimit(1).fixedSize()
                        .frame(maxWidth: .infinity).frame(height: 34)
                        .foregroundColor(ativo ? .royal : .suave)
                        .background(Capsule().fill(ativo ? Color.white : .clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(ativo ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Capsule().fill(Color.borda))
        .accessibilityElement(children: .contain).accessibilityLabel("Emoção")
    }

    // MARK: controles

    @ViewBuilder var controles: some View {
        if e.convertendo {
            VStack(spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(e.andamento).font(fonte(14)).foregroundColor(.suave)
                    Spacer()
                    Text("\(Int(e.fracao * 100))%").font(fonte(22, .bold)).monospacedDigit()
                }
                HStack(spacing: 16) {
                    Barra(fracao: e.fracao, trilho: .borda, cheia: .royal)
                    Button("Cancelar") { e.cancelar() }.buttonStyle(Botao())
                }
            }
            .frame(height: 66)
        } else {
            HStack(spacing: 10) {
                Button { e.alternarGravacao() } label: {
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: e.gravando ? 2 : 6).fill(Color.alerta).frame(width: 12, height: 12)
                        Text(e.gravando ? "Parar" : "Gravar")
                    }
                }
                .buttonStyle(Botao())
                Button("Abrir áudio") {
                    if let u = escolherAudios(varios: false, "Escolha a sua interpretação.").first { e.usar(u) }
                }
                .buttonStyle(Botao()).disabled(e.gravando)
                Button(ajustes ? "Fechar ajustes" : "Ajustes") { ajustes.toggle() }.buttonStyle(Botao())
                Spacer(minLength: 0)
                Button("Converter") { e.converter() }
                    .buttonStyle(Botao(tipo: .cheio)).keyboardShortcut(.defaultAction)
                    .disabled(e.voz == nil || e.sua == nil || e.gravando)
            }
            .frame(height: 66)
        }
    }

    var painelAjustes: some View {
        VStack(spacing: 14) {
            HStack(spacing: 32) {
                controle("Seguir a minha entonação", $e.melodia, 0...1, 0.05, "%.2f")
                controle("Intensidade da emoção", $e.intensidade, 0...1.5, 0.1, "%.1f")
            }
            HStack(spacing: 32) {
                controle("Qualidade (maior demora mais)", $e.passos, 5...40, 1, "%.0f")
                controle("Força da voz clonada", $e.forca, 0.3...1.5, 0.1, "%.1f")
            }
            HStack(spacing: 10) {
                Text("Variação").font(fonte(13))
                Stepper("\(e.variacao)", value: $e.variacao, in: 1...999).font(fonte(14, .semibold))
                Text("Mude o número para ouvir outra tentativa.").font(fonte(13)).foregroundColor(.suave)
                Spacer()
            }
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.white))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.borda))
        .disabled(e.convertendo)
    }

    func controle(_ t: String, _ v: Binding<Double>, _ faixa: ClosedRange<Double>, _ passo: Double,
                  _ formato: String) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(t).font(fonte(13))
                Spacer()
                Text(String(format: formato, locale: brasil, v.wrappedValue)).font(fonte(13, .semibold)).monospacedDigit()
            }
            Slider(value: Binding(get: { v.wrappedValue },
                                  set: { v.wrappedValue = ($0 / passo).rounded() * passo }), in: faixa)
                .tint(.royal).controlSize(.small).labelsHidden().accessibilityLabel(t)
        }
    }

    var rodape: some View {
        HStack(spacing: 12) {
            Text(e.aviso?.texto ?? dica).font(fonte(13)).foregroundColor(e.aviso?.erro == true ? .alerta : .suave)
                .fixedSize(horizontal: false, vertical: true)
            if e.aviso?.microfone == true {
                Button("Abrir Preferências") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
                }
                .buttonStyle(.plain).font(fonte(13, .semibold)).foregroundColor(.royal)
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 34, alignment: .top)
    }

    var dica: String {
        if e.gravando { return "Gravando. Fale com a emoção que você quer ouvir." }
        if e.convertendo { return "Você pode continuar usando o Mac enquanto isso." }
        if e.voz == nil { return "Comece adicionando uma voz." }
        if e.sua == nil { return "Agora grave a sua interpretação." }
        return "Tudo pronto para converter."
    }
}
