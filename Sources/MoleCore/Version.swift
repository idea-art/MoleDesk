import Foundation

/// 单一版本号来源：About 面板、设置页、CLI `--version`、包元数据都从这里取。
/// 改版本只需改这一处。
public enum AppVersion {
    public static let current = "1.1.2"
    public static let name = "MoleDesk"
    public static let tagline = "Mole CLI companion"
}
