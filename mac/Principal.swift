import AppKit
import SwiftUI

struct Raiz: View {
    @ObservedObject var inst: Instalador
    @ObservedObject var estudio: Estudio

    var body: some View {
        Group {
            if inst.fase == .pronto { TelaEstudio(e: estudio) } else { TelaInstalar(inst: inst) }
        }
        .frame(minWidth: 900, idealWidth: 940, maxWidth: .infinity, minHeight: 640, idealHeight: 700, maxHeight: .infinity)
        .ignoresSafeArea()
        .preferredColorScheme(.light)
    }
}

#if !TESTE
final class Delegado: NSObject, NSApplicationDelegate {
    let inst = Instalador()
    let estudio = Estudio()

    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ n: Notification) {
        inst.parar()
        estudio.desligarMotor()
    }
}

@main
struct MeuClonador: App {
    @NSApplicationDelegateAdaptor(Delegado.self) var delegado

    var body: some Scene {
        WindowGroup {
            Raiz(inst: delegado.inst, estudio: delegado.estudio)
        }
        .windowStyle(.hiddenTitleBar)
        .commands { CommandGroup(replacing: .newItem) {} }
    }
}
#endif
