import AppKit

signal(SIGPIPE,SIG_IGN)
let service=try EngineService(Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/Engine"))
guard restrictUI()==0 else{service.close();exit(77)}
let app=NSApplication.shared
let controller=MainActor.assumeIsolated {Lola(service)}
app.setActivationPolicy(.regular)
app.delegate=controller
app.run()
