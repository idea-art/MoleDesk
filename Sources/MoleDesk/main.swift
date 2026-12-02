import AppKit
import Foundation
import MoleCore

// 显式入口：headless 自检不创建 run loop；只有 GUI 模式才启动 NSApplication。
// 这样 --selftest / --uitest 能在 CI / 命令行沙箱里稳定运行。
var args = Array(CommandLine.arguments.dropFirst())
// LaunchServices 启动时某些环境会丢弃 --args；保留一个显式的参数文件通道用于自动化。
if args.isEmpty,
   let file = try? String(contentsOfFile: "/tmp/moledesk_launch_args", encoding: .utf8) {
    args = file.split(whereSeparator: \.isWhitespace).map(String.init)
}
AppLaunchLog.note("process start args=\(args)")
if let i = args.firstIndex(of: "--out"), i + 1 < args.count {
    AppLaunchLog.outPath = args[i + 1]
}

// 本地化必须在任何界面文案构造之前完成：
// `--lang <code>` 优先级最高，其次是设置页里的选择，最后跟随系统语言。
let explicitLang: String? = {
    if let i = args.firstIndex(of: "--lang"), i + 1 < args.count { return args[i + 1] }
    return nil
}()
L10n.bootstrap(explicit: explicitLang, stored: MoleSettings.shared.appLanguage)
AppLaunchLog.note("locale active=\(L10n.activeCode)")

AppDelegate.handleHeadless(args: args)

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate

// SIGTERM / SIGINT（pkill、launchd、脚本）不会走 applicationWillTerminate，
// 这里接管信号后主动终止 Mole 子进程树，避免 App 退出后留下 mo / status-go 孤儿。
let terminationSources: [DispatchSourceSignal] = [SIGTERM, SIGINT].map { sig in
    signal(sig, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
    source.setEventHandler {
        PageTask.cancelAll()
        PTYSession.terminateAll()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { exit(0) }
    }
    source.resume()
    return source
}

app.setActivationPolicy(.regular)
app.mainMenu = AppMenu.build()
if args.contains("--light") { app.appearance = NSAppearance(named: .aqua) }
if args.contains("--dark") { app.appearance = NSAppearance(named: .darkAqua) }
delegate.start(args: args)
app.activate(ignoringOtherApps: true)
app.run()
