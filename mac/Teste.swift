// Só para o teste automático: usa as classes e telas de verdade, do zero até converter.
import AppKit
import SwiftUI

@main
struct Teste {
    static let janela = NSWindow(contentRect: NSRect(x: 30, y: 60, width: 940, height: 700),
                                 styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                 backing: .buffered, defer: false)

    static func espera(_ s: Double, ate pronto: () -> Bool = { false }) {
        let fim = Date().addingTimeInterval(s)
        while Date() < fim && !pronto() { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    }

    static func foto<V: View>(_ nome: String, _ v: V) {
        janela.contentView = NSHostingView(rootView: v.ignoresSafeArea().preferredColorScheme(.light))
        espera(1)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-o", "-l\(janela.windowNumber)", CommandLine.arguments[1] + "/\(nome).png"]
        try? p.run()
        p.waitUntilExit()
    }

    static func exija(_ ok: Bool, _ o: String) {
        print(ok ? "OK    " : "FALHOU", o)
        if !ok { exit(1) }
    }

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.finishLaunching()
        janela.titlebarAppearsTransparent = true
        janela.titleVisibility = .hidden
        janela.makeKeyAndOrderFront(nil)
        let audio = URL(fileURLWithPath: CommandLine.arguments[2])

        let inst = Instalador()
        exija(inst.fase == .precisa, "começa pedindo a instalação")
        foto("1-entrada", TelaInstalar(inst: inst))
        inst.comecar()
        espera(25)
        foto("2-instalando", TelaInstalar(inst: inst))
        var marcas: [Int] = []
        espera(1500) {
            let n = Int(inst.fracao * 100)
            if marcas.last != n { marcas.append(n) }
            return inst.fase != .instalando
        }
        print("andamento:", marcas)
        exija(inst.fase == .pronto && marcas.count > 15, "instalou: \(inst.fase)")
        exija(Instalador().fase == .pronto, "na próxima abertura não instala de novo")

        try! FileManager.default.removeItem(at: Pastas.dados.appendingPathComponent("instalado.txt"))
        let resto = Pastas.dados.appendingPathComponent("seed-vc/velho.bin")
        try! FileManager.default.createDirectory(at: resto.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! Data(count: 1000).write(to: resto)
        let vozAntiga = Pastas.dados.appendingPathComponent("minhas_vozes/Teste/a.txt")
        try! FileManager.default.createDirectory(at: vozAntiga.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! Data(count: 10).write(to: vozAntiga)
        let velho = Instalador()
        exija(velho.fase == .precisa && velho.faltaGB < 0.8, "atualização aproveita o que já baixou: falta \(velho.faltaGB) GB")
        foto("9-atualizar", TelaInstalar(inst: velho))
        velho.comecar()
        espera(400) { velho.fase != .instalando }
        exija(velho.fase == .pronto, "atualizou")
        exija(!FileManager.default.fileExists(atPath: resto.path) && FileManager.default.fileExists(atPath: vozAntiga.path),
              "tirou o motor antigo e manteve as vozes")
        try! FileManager.default.removeItem(at: vozAntiga.deletingLastPathComponent())

        let e = Estudio()
        foto("3-vazio", TelaEstudio(e: e))
        try! e.salvarVoz("Narradora", [audio.appendingPathComponent("voz.wav")])
        try! e.salvarVoz("Vovô", [audio.appendingPathComponent("voz.wav")])
        e.voz = "Narradora"
        e.usar(audio.appendingPathComponent("fala.wav"))
        exija(e.sua != nil, "abriu a interpretação")
        func recusa(_ o: String, _ acao: () throws -> Void) {
            do { try acao(); exija(false, "devia recusar: \(o)") } catch { print("OK     recusou \(o): \(error.localizedDescription)") }
        }
        try! e.criarPasta("Personagens")
        try! e.moverVoz("Vovô", para: "Personagens")
        try! e.salvarVoz("Vilão", [audio.appendingPathComponent("voz.wav")], pasta: "Personagens")
        exija(e.voz == "Personagens/Vilão" && e.vozes == ["Personagens/Vilão", "Personagens/Vovô", "Narradora"], "pastas: \(e.vozes)")
        recusa("nome repetido") { try e.renomearVoz("Personagens/Vilão", "Vovô") }
        recusa("pasta repetida") { try e.criarPasta("Narradora") }
        recusa("voz com nome de pasta") { try e.salvarVoz("personagens", [audio.appendingPathComponent("voz.wav")]) }
        recusa("nome vazio") { try e.renomearVoz("Narradora", " / ") }
        try! e.renomearVoz("Personagens/Vilão", "vilão")
        try! e.renomearPasta("Personagens", "Novela")
        exija(e.voz == "Novela/vilão" && e.pastas == ["Novela"], "renomeou voz e pasta: \(e.vozes)")
        try! e.desfazerPasta("Novela")
        exija(e.voz == "vilão" && e.pastas.isEmpty && e.vozes.count == 3, "desfez a pasta e manteve as vozes: \(e.vozes)")
        try! e.criarPasta("Personagens")
        try! e.criarPasta("Testes")
        for v in ["vilão", "Vovô", "Narradora"] { try! e.moverVoz(v, para: "Personagens") }
        try! e.salvarVoz("Locutor", [audio.appendingPathComponent("voz.wav")])
        e.voz = "Personagens/Narradora"
        foto("10-renomear", FolhaNome(e: e, folha: .renomearVoz("Personagens/Narradora")))
        foto("11-nova-voz", FolhaNome(e: e, folha: .novaVoz, novos: [audio.appendingPathComponent("voz.wav")]))
        foto("4-pronto", TelaEstudio(e: e))
        e.passos = 12
        e.converter()
        var vistos: [Int] = []
        var fotografou = false
        espera(900) {
            let n = Int(e.fracao * 100)
            if vistos.last != n { vistos.append(n) }
            if n > 40 && !fotografou { fotografou = true; foto("5-convertendo", TelaEstudio(e: e)) }
            return !e.convertendo
        }
        print("porcentagens:", vistos, "|", e.aviso?.texto ?? "")
        exija(e.clone != nil && vistos.count > 8, "converteu sem internet")
        e.pararSom()
        foto("6-resultado", TelaEstudio(e: e, ajustes: true))
        try! e.renomearVoz("Personagens/Narradora", "Narradora 2")
        exija(e.vozDoClone == "Personagens/Narradora 2", "o áudio pronto acompanha o nome novo da voz")
        let antes = e.clone!.duracao
        e.clima = "suspense"
        espera(15) { e.clone!.duracao > antes * 1.05 }
        exija(e.clone!.duracao > antes * 1.05, "suspense sem reconverter: \(antes) s -> \(e.clone!.duracao) s")
        e.pararSom()
        foto("6b-suspense", TelaEstudio(e: e))
        e.converter()
        espera(3)
        e.cancelar()
        exija(!e.convertendo, "cancelou")
        inst.fase = .erro("Não consegui baixar os modelos de voz. Confira a internet e tente de novo.")
        foto("7-erro", TelaInstalar(inst: inst))
        exit(0)
    }
}
