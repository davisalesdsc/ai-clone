import AVFoundation
import AppKit
import SwiftUI

enum Pastas {
    static let dados: URL = {
        if let p = ProcessInfo.processInfo.environment["MEUCLONADOR_DADOS"] { return URL(fileURLWithPath: p) }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MeuClonador")
    }()
    static let vozes = dados.appendingPathComponent("minhas_vozes")
    static let recursos: URL = {
        if let p = ProcessInfo.processInfo.environment["MEUCLONADOR_RECURSOS"] { return URL(fileURLWithPath: p) }
        return Bundle.main.resourceURL!.appendingPathComponent("motor")
    }()
}

/// Lê a saída de um processo linha a linha, na thread principal.
func lerLinhas(_ cano: Pipe, _ receber: @escaping (String) -> Void) {
    var sobra = Data()
    cano.fileHandleForReading.readabilityHandler = { h in
        let d = h.availableData
        if d.isEmpty { h.readabilityHandler = nil; return }
        sobra.append(d)
        while let i = sobra.firstIndex(of: 10) {
            let linha = String(decoding: sobra[sobra.startIndex..<i], as: UTF8.self)
            sobra.removeSubrange(sobra.startIndex...i)
            DispatchQueue.main.async { receber(linha) }
        }
    }
}

// MARK: - Instalação

final class Instalador: ObservableObject {
    enum Fase: Equatable { case precisa, instalando, erro(String), pronto }
    static let ocupaGB = 2.4
    @Published var fase: Fase
    @Published var fracao = 0.0
    @Published var texto = ""
    private var processo: Process?
    private var motivo: String?

    init() {
        let atual = try? Data(contentsOf: Pastas.recursos.appendingPathComponent("requirements.txt"))
        let feito = try? Data(contentsOf: Pastas.dados.appendingPathComponent("instalado.txt"))
        fase = atual != nil && atual == feito ? .pronto : .precisa
    }

    private static func tamanhoGB(_ pastas: [String]) -> Double {
        var soma = 0
        for pasta in pastas {
            let itens = FileManager.default.enumerator(at: Pastas.dados.appendingPathComponent(pasta),
                                                       includingPropertiesForKeys: [.totalFileAllocatedSizeKey])
            while let u = itens?.nextObject() as? URL {
                soma += (try? u.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0
            }
        }
        return Double(soma) / 1e9
    }

    /// Quanto ainda falta baixar, descontando o que uma versão anterior já deixou no Mac.
    lazy var faltaGB = max(0, Self.ocupaGB - Self.tamanhoGB(
        ["venv", "python", "modelos/hub/models--ResembleAI--Chatterbox-Multilingual-pt-br"]))

    /// Motor antigo, que o instalador apaga antes de baixar o novo.
    private lazy var sobraGB = Self.tamanhoGB(
        ["seed-vc", "modelos/hub/models--facebook--hubert-large-ll60k", "modelos/hub/models--openai--whisper-small"])

    var livreGB: Double {
        let casa = URL(fileURLWithPath: NSHomeDirectory())
        let v = try? casa.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return Double(v?.volumeAvailableCapacityForImportantUsage ?? 0) / 1e9 + sobraGB
    }

    func comecar() {
        motivo = nil
        fracao = 0
        texto = "Preparando"
        fase = .instalando
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [Pastas.recursos.appendingPathComponent("instalar.sh").path]
        let saida = Pipe()
        p.standardOutput = saida
        lerLinhas(saida) { [weak self] linha in
            guard let self = self else { return }
            let partes = linha.split(separator: " ", maxSplits: 2).map(String.init)
            if linha.hasPrefix("@passo "), partes.count == 3, let n = Double(partes[1]) {
                self.fracao = max(self.fracao, n / 100)
                self.texto = partes[2]
            } else if linha.hasPrefix("@erro ") {
                self.motivo = String(linha.dropFirst(6))
            }
        }
        p.terminationHandler = { [weak self] p in
            // Espera um instante pelas últimas linhas da saída.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                guard let self = self else { return }
                self.processo = nil
                self.fase = p.terminationStatus == 0
                    ? .pronto : .erro(self.motivo ?? "A instalação parou antes do fim. Tente de novo.")
            }
        }
        do { try p.run(); processo = p } catch { fase = .erro(error.localizedDescription) }
    }

    func parar() { processo?.terminate() }

    func abrirDetalhes() {
        NSWorkspace.shared.open(Pastas.dados.appendingPathComponent("instalacao.log"))
    }
}

// MARK: - Estúdio

struct Audio {
    let url: URL
    let duracao: Double
    let picos: [CGFloat]

    init(_ url: URL, barras: Int = 90) throws {
        let f = try AVAudioFile(forReading: url)
        guard f.length > 0, let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: 65536) else {
            throw NSError(domain: "audio", code: 1, userInfo: [NSLocalizedDescriptionKey: "O arquivo está vazio."])
        }
        var p = [Float](repeating: 0, count: barras)
        var pos: Int64 = 0
        while pos < f.length {
            try f.read(into: b)
            if b.frameLength == 0 { break }
            let c = b.floatChannelData![0]
            for i in 0..<Int(b.frameLength) {
                let k = min(barras - 1, Int((pos + Int64(i)) * Int64(barras) / f.length))
                p[k] = max(p[k], abs(c[i]))
            }
            pos += Int64(b.frameLength)
        }
        let topo = max(p.max() ?? 0, 1e-6)
        self.url = url
        duracao = Double(f.length) / f.processingFormat.sampleRate
        picos = p.map { CGFloat($0 / topo) }
    }
}

final class Estudio: NSObject, ObservableObject, AVAudioPlayerDelegate {
    enum Lado { case sua, clone }
    struct Aviso: Equatable { var texto: String; var erro = false; var microfone = false }

    @Published var vozes: [String] = []
    @Published var pastas: [String] = []
    @Published var voz: String?
    @Published var sua: Audio?
    @Published var clone: Audio?
    @Published var vozDoClone: String?
    @Published var gravando = false
    @Published var niveis: [CGFloat] = []
    @Published var tempoGravado = 0.0
    @Published var tocando: Lado?
    @Published var posicao = 0.0
    @Published var convertendo = false
    @Published var fracao = 0.0
    @Published var andamento = ""
    @Published var aviso: Aviso?

    @Published var forca = 0.7
    @Published var passos = 15.0
    @Published var variacao = 1
    @Published var clima = "natural" { didSet { if clima != oldValue { colorir() } } }
    @Published var intensidade = 0.6 { didSet { if intensidade != oldValue { colorir() } } }
    @Published var melodia = 0.3 { didSet { if melodia != oldValue { colorir() } } }

    static let climas = [("natural", "Como falei"), ("alegre", "Alegre"), ("animado", "Animado"),
                         ("suspense", "Suspense"), ("drama", "Drama"), ("triste", "Triste"), ("bravo", "Bravo")]
    private struct Cor: Equatable { var clima: String; var intensidade: Double; var melodia: Double }
    private var cor: Cor { Cor(clima: clima, intensidade: intensidade, melodia: melodia) }
    private var corPedida: Cor?
    private var bruto: (som: String, fala: String)?
    private var espera: DispatchWorkItem?

    private var gravador: AVAudioRecorder?
    private var tocador: AVAudioPlayer?
    private var relogio: Timer?
    private var motor: Process?
    private var entrada: FileHandle?
    private var inicio = Date()
    private var primeiroPasso: Date?
    private var falaPedida = ""

    override init() {
        super.init()
        lerVozes()
    }

    // MARK: vozes

    // Cada voz é uma pasta com áudios. Uma pasta sem áudio serve para organizar e guarda vozes dentro;
    // nesse caso a voz é conhecida como "Pasta/Voz".

    static func nomeCurto(_ voz: String) -> String { String(voz.split(separator: "/").last ?? "") }
    static func pastaDe(_ voz: String) -> String? {
        let p = voz.split(separator: "/")
        return p.count > 1 ? String(p[0]) : nil
    }
    private static func juntar(_ pasta: String?, _ nome: String) -> String { pasta.map { "\($0)/\(nome)" } ?? nome }

    private func itens(_ url: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? [])
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    func lerVozes() {
        try? FileManager.default.createDirectory(at: Pastas.vozes, withIntermediateDirectories: true)
        var soltas: [String] = [], guardadas: [String] = [], grupos: [String] = []
        for d in itens(Pastas.vozes) where d.hasDirectoryPath {
            let dentro = itens(d)
            if dentro.contains(where: { !$0.hasDirectoryPath }) {
                soltas.append(d.lastPathComponent)
            } else {
                grupos.append(d.lastPathComponent)
                guardadas += dentro.filter(\.hasDirectoryPath).map { "\(d.lastPathComponent)/\($0.lastPathComponent)" }
            }
        }
        pastas = grupos
        vozes = guardadas + soltas
        if voz == nil || !vozes.contains(voz!) { voz = vozes.first }
    }

    private func erro(_ texto: String) -> NSError {
        NSError(domain: "vozes", code: 1, userInfo: [NSLocalizedDescriptionKey: texto])
    }

    private func limpar(_ nome: String) throws -> String {
        let limpo = nome.filter { $0.isLetter || $0.isNumber || " -_()".contains($0) }
            .trimmingCharacters(in: .whitespaces)
        if limpo.isEmpty { throw erro("Use letras ou números no nome.") }
        return limpo
    }

    /// Muda uma voz ou pasta de lugar ou de nome, sem nunca passar por cima de outra.
    private func mudar(_ de: String, _ para: String) throws {
        if de == para { return }
        if convertendo { throw erro("Espere a conversão terminar.") }
        let destino = Pastas.vozes.appendingPathComponent(para)
        // Trocar só maiúsculas por minúsculas aponta para a mesma pasta no Mac.
        if de.lowercased() != para.lowercased(), FileManager.default.fileExists(atPath: destino.path) {
            throw erro("Já existe \"\(Self.nomeCurto(para))\" nesse lugar.")
        }
        try FileManager.default.moveItem(at: Pastas.vozes.appendingPathComponent(de), to: destino)
        func novo(_ v: String?) -> String? {
            guard let v = v else { return nil }
            return v == de ? para : v.hasPrefix(de + "/") ? para + v.dropFirst(de.count) : v
        }
        vozDoClone = novo(vozDoClone)
        voz = novo(voz)
        lerVozes()
    }

    func renomearVoz(_ v: String, _ nome: String) throws {
        try mudar(v, Self.juntar(Self.pastaDe(v), try limpar(nome)))
    }

    func moverVoz(_ v: String, para pasta: String?) throws {
        try mudar(v, Self.juntar(pasta, Self.nomeCurto(v)))
    }

    func renomearPasta(_ p: String, _ nome: String) throws { try mudar(p, try limpar(nome)) }

    @discardableResult
    func criarPasta(_ nome: String) throws -> String {
        let final = try limpar(nome)
        let url = Pastas.vozes.appendingPathComponent(final)
        if FileManager.default.fileExists(atPath: url.path) { throw erro("Já existe \"\(final)\".") }
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        lerVozes()
        return final
    }

    /// Tira as vozes de dentro e remove a pasta vazia.
    func desfazerPasta(_ p: String) throws {
        let dentro = vozes.filter { Self.pastaDe($0) == p }
        if let v = dentro.first(where: {
            FileManager.default.fileExists(atPath: Pastas.vozes.appendingPathComponent(Self.nomeCurto($0)).path)
        }) { throw erro("Já existe \"\(Self.nomeCurto(v))\" fora da pasta. Renomeie uma das duas antes.") }
        for v in dentro { try moverVoz(v, para: nil) }
        try FileManager.default.trashItem(at: Pastas.vozes.appendingPathComponent(p), resultingItemURL: nil)
        lerVozes()
    }

    func salvarVoz(_ nome: String, _ arquivos: [URL], pasta: String? = nil) throws {
        let limpo = try limpar(nome)
        if pasta == nil, pastas.contains(where: { $0.lowercased() == limpo.lowercased() }) {
            throw erro("Já existe uma pasta com esse nome.")
        }
        let final = Self.juntar(pasta, limpo)
        let destino = Pastas.vozes.appendingPathComponent(final)
        let fm = FileManager.default
        try fm.createDirectory(at: destino, withIntermediateDirectories: true)
        for a in arquivos {
            let ext = a.pathExtension.lowercased()
            try fm.copyItem(at: a, to: destino.appendingPathComponent("\(UUID().uuidString.prefix(8)).\(ext)"))
        }
        lerVozes()
        voz = vozes.first { $0.lowercased() == final.lowercased() } ?? voz
        aviso = nil
    }

    func apagarVoz(_ nome: String) {
        try? FileManager.default.trashItem(at: Pastas.vozes.appendingPathComponent(nome), resultingItemURL: nil)
        lerVozes()
    }

    // MARK: gravação

    func alternarGravacao() {
        if gravando { pararGravacao(); return }
        AVCaptureDevice.requestAccess(for: .audio) { pode in
            DispatchQueue.main.async {
                if pode { self.gravar() } else {
                    self.aviso = Aviso(texto: "O Mac não liberou o microfone para o Meu Clonador.",
                                       erro: true, microfone: true)
                }
            }
        }
    }

    private func gravar() {
        pararSom()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("gravacao-\(UUID().uuidString).wav")
        do {
            let g = try AVAudioRecorder(url: url, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false])
            g.isMeteringEnabled = true
            guard g.record() else { throw NSError(domain: "microfone", code: 1) }
            gravador = g
        } catch {
            aviso = Aviso(texto: "Não consegui usar o microfone. Confira se ele está conectado.", erro: true)
            return
        }
        aviso = nil
        niveis = []
        tempoGravado = 0
        gravando = true
        ligarRelogio()
    }

    private func pararGravacao() {
        guard let g = gravador else { return }
        let maior = niveis.max() ?? 0
        g.stop()
        gravador = nil
        gravando = false
        if maior < 0.02 {
            sua = nil
            aviso = Aviso(texto: "A gravação saiu muda. Confira o microfone.", erro: true, microfone: true)
        } else {
            usar(g.url)
        }
    }

    func usar(_ url: URL) {
        pararSom()
        do {
            sua = try Audio(url)
            aviso = nil
        } catch {
            aviso = Aviso(texto: "Não consegui abrir esse áudio. Use WAV, MP3 ou M4A.", erro: true)
        }
    }

    // MARK: som

    func tocar(_ lado: Lado) {
        let mesmo = tocando == lado
        pararSom()
        guard !mesmo, !gravando, let a = lado == .sua ? sua : clone,
              let t = try? AVAudioPlayer(contentsOf: a.url) else { return }
        t.delegate = self
        t.play()
        tocador = t
        tocando = lado
        ligarRelogio()
    }

    func pararSom() {
        tocador?.stop()
        tocador = nil
        tocando = nil
        posicao = 0
    }

    func audioPlayerDidFinishPlaying(_ p: AVAudioPlayer, successfully ok: Bool) {
        DispatchQueue.main.async { if p === self.tocador { self.pararSom() } }
    }

    private func ligarRelogio() {
        relogio?.invalidate()
        relogio = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] r in
            guard let self = self else { r.invalidate(); return }
            if let g = self.gravador {
                g.updateMeters()
                self.niveis.append(CGFloat(pow(10, g.averagePower(forChannel: 0) / 32)))
                self.tempoGravado = g.currentTime
            } else if let t = self.tocador {
                self.posicao = t.duration > 0 ? t.currentTime / t.duration : 0
            } else {
                r.invalidate()
            }
        }
    }

    // MARK: conversão

    func converter() {
        guard !convertendo, !gravando, let voz = voz, let sua = sua else { return }
        pararSom()
        aviso = nil
        clone = nil
        vozDoClone = voz
        fracao = 0
        andamento = motor == nil ? "Abrindo o motor de voz" : "Ouvindo a sua interpretação"
        convertendo = true
        inicio = Date()
        primeiroPasso = nil
        let pedido: [String: Any] = ["gravacao": sua.url.path, "voz": voz, "passos": Int(passos),
                                     "forca": forca,
                                     "variacao": variacao, "clima": clima, "intensidade": intensidade,
                                     "melodia": melodia]
        corPedida = cor
        falaPedida = sua.url.path
        do {
            if motor == nil { try ligarMotor() }
            try pedir(pedido)
        } catch {
            falhou("O motor de voz não abriu: \(error.localizedDescription)")
        }
    }

    private func pedir(_ pedido: [String: Any]) throws {
        var d = try JSONSerialization.data(withJSONObject: pedido)
        d.append(10)
        try entrada?.write(contentsOf: d)
    }

    /// Troca a emoção do áudio que já foi convertido, sem converter de novo.
    private func colorir() {
        espera?.cancel()
        guard !convertendo, clone != nil else { return }
        let t = DispatchWorkItem { [weak self] in
            guard let self = self, !self.convertendo, let c = self.clone, let b = self.bruto,
                  self.cor != self.corPedida else { return }
            do {
                if self.motor == nil { try self.ligarMotor() }
                self.pararSom()
                self.corPedida = self.cor
                try self.pedir(["so_emocao": true, "bruto": b.som, "gravacao": b.fala, "arquivo": c.url.path,
                                "voz": self.vozDoClone ?? "",
                                "clima": self.clima, "intensidade": self.intensidade, "melodia": self.melodia])
            } catch { self.falhou("Não consegui trocar a emoção: \(error.localizedDescription)") }
        }
        espera = t
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: t)
    }

    func cancelar() {
        convertendo = false
        desligarMotor()
        aviso = Aviso(texto: "Conversão cancelada.")
    }

    func desligarMotor() {
        let m = motor
        motor = nil
        entrada = nil
        m?.terminate()
    }

    private func ligarMotor() throws {
        let p = Process()
        p.executableURL = Pastas.dados.appendingPathComponent("venv/bin/python")
        p.arguments = [Pastas.recursos.appendingPathComponent("servidor.py").path]
        p.currentDirectoryURL = Pastas.dados
        var amb = ProcessInfo.processInfo.environment
        amb["MEUCLONADOR_DADOS"] = Pastas.dados.path
        amb["HF_HOME"] = Pastas.dados.appendingPathComponent("modelos").path
        amb["HF_HUB_OFFLINE"] = "1"  // tudo já foi baixado na instalação
        amb["PYTORCH_ENABLE_MPS_FALLBACK"] = "1"
        amb["PATH"] = Pastas.dados.appendingPathComponent("bin").path + ":/usr/bin:/bin"
        p.environment = amb
        let vai = Pipe(), volta = Pipe()
        p.standardInput = vai
        p.standardOutput = volta
        let log = Pastas.dados.appendingPathComponent("motor.log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        p.standardError = try FileHandle(forWritingTo: log)
        lerLinhas(volta) { [weak self, weak p] linha in
            guard let self = self, p === self.motor else { return }
            self.receber(linha)
        }
        p.terminationHandler = { [weak self] p in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                guard let self = self, self.motor === p else { return }
                self.desligarMotor()
                if self.convertendo {
                    self.falhou("O motor de voz fechou sozinho. Pode ser falta de memória: feche outros programas e tente de novo.")
                }
            }
        }
        try p.run()
        motor = p
        entrada = vai.fileHandleForWriting
    }

    private func receber(_ linha: String) {
        guard let d = linha.data(using: .utf8),
              let r = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return }
        switch r["tipo"] as? String {
        case "cor":
            guard !convertendo, let c = clone, let novo = try? Audio(c.url) else { return }
            clone = novo
            aviso = nil
            if cor != corPedida { colorir() } else { tocar(.clone) }
        case "passo":
            guard convertendo else { return }
            let feito = r["feito"] as? Int ?? 0, total = max(1, r["total"] as? Int ?? 1)
            // Antes dos passos vem a leitura do áudio (5%); depois, a montagem do som (5%).
            fracao = 0.05 + 0.90 * Double(feito) / Double(total)
            if feito >= total { andamento = "Montando o áudio final"; return }
            andamento = "Convertendo"
            if let p = primeiroPasso, feito > 1 {
                let falta = Date().timeIntervalSince(p) / Double(feito - 1) * Double(total - feito)
                andamento = "Convertendo, \(tempoFalado(falta))"
            } else if primeiroPasso == nil { primeiroPasso = Date() }
        case "fim":
            guard convertendo else { return }
            convertendo = false
            fracao = 1
            bruto = (r["bruto"] as? String ?? "", falaPedida)
            do {
                clone = try Audio(URL(fileURLWithPath: r["arquivo"] as? String ?? ""))
                let levou = Int(r["levou"] as? Double ?? 0)
                aviso = Aviso(texto: "Pronto em \(levou) s, usando \(r["onde"] as? String == "processador" ? "o processador" : "a placa gráfica").")
                if cor != corPedida { colorir() } else { tocar(.clone) }
            } catch { falhou("Não consegui abrir o áudio convertido.") }
        case "erro":
            falhou("Não deu certo: \(r["mensagem"] as? String ?? "erro desconhecido")")
        default: break
        }
    }

    private func falhou(_ texto: String) {
        convertendo = false
        aviso = Aviso(texto: texto, erro: true)
    }

    func salvarClone() {
        guard let c = clone else { return }
        let p = NSSavePanel()
        p.allowedContentTypes = [.wav]
        p.nameFieldStringValue = "\(vozDoClone.map(Self.nomeCurto) ?? "Voz clonada").wav"
        guard p.runModal() == .OK, let destino = p.url else { return }
        do {
            try? FileManager.default.removeItem(at: destino)
            try FileManager.default.copyItem(at: c.url, to: destino)
            aviso = Aviso(texto: "Salvo em \(destino.lastPathComponent).")
        } catch { aviso = Aviso(texto: "Não consegui salvar: \(error.localizedDescription)", erro: true) }
    }
}

func tempoFalado(_ s: Double) -> String {
    if s < 5 { return "quase lá" }
    if s < 60 { return "faltam uns \(Int((s / 5).rounded(.up)) * 5) s" }
    return "faltam uns \(Int((s / 60).rounded(.up))) min"
}

func relogio(_ s: Double) -> String { String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }

/// Escolha de arquivos de áudio na janela padrão do Mac.
func escolherAudios(varios: Bool, _ mensagem: String) -> [URL] {
    let p = NSOpenPanel()
    p.allowedContentTypes = [.audio]
    p.allowsMultipleSelection = varios
    p.message = mensagem
    return p.runModal() == .OK ? p.urls : []
}
