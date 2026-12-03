import Foundation

/// Which tools the user has added. Persisted as a list of tool ids.
///
/// ```
/// 如果 从来没存过（这个功能上线前的老用户 / 全新安装）：
///     全部功能都算已添加 —— 保持以前「全都显示」的样子
/// 否则：
///     只有列表里的功能算已添加
///     以后新写的功能不在列表里 → 默认不添加，要用户自己去设置里加
/// ```
///
/// Pure logic over a `UserDefaults` instance so it can be unit-tested.
struct ToolSelection {
    static let key = "tools.enabled.v1"

    let defaults: UserDefaults
    let knownIDs: [String]

    init(defaults: UserDefaults = .standard, knownIDs: [String]) {
        self.defaults = defaults
        self.knownIDs = knownIDs
    }

    /// Added tool ids, in catalog order. Ids of tools that no longer exist are dropped.
    func load() -> [String] {
        guard let saved = defaults.stringArray(forKey: Self.key) else { return knownIDs }
        let set = Set(saved)
        return knownIDs.filter(set.contains)
    }

    /// Returns the new list (catalog order) and persists it.
    @discardableResult
    func set(_ id: String, enabled: Bool) -> [String] {
        var set = Set(load())
        if enabled { set.insert(id) } else { set.remove(id) }
        let ordered = knownIDs.filter(set.contains)
        defaults.set(ordered, forKey: Self.key)
        return ordered
    }
}
