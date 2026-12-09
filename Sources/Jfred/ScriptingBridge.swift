import AppKit
import JfredCore

/// AppleScript `search` command. The sdef class name is `JfredSearchCommand`.
@objc(JfredSearchCommand)
final class JfredSearchCommand: NSScriptCommand {
    override func performDefaultImplementation() -> Any? {
        let query = Self.text(directParameter)
        let show = Self.flag(evaluatedArguments?["show"], default: true)
        let error = Self.withModel { model in
            model.performScriptSearch(query: query, show: show)
        }
        apply(error)
        return nil
    }
}

/// AppleScript `run trigger` command. The sdef class name is `JfredRunTriggerCommand`.
@objc(JfredRunTriggerCommand)
final class JfredRunTriggerCommand: NSScriptCommand {
    override func performDefaultImplementation() -> Any? {
        let trigger = Self.text(directParameter)
        let workflow = Self.text(evaluatedArguments?["workflow"])
        let argument = Self.text(evaluatedArguments?["argument"])
        let error = Self.withModel { model in
            model.performScriptRunTrigger(name: trigger, workflow: workflow, argument: argument)
        }
        apply(error)
        return nil
    }
}

extension NSScriptCommand {
    fileprivate func apply(_ error: String?) {
        guard let error else { return }
        scriptErrorNumber = error == "Jfred is not ready." ? -600 : -1728
        scriptErrorString = error
    }

    fileprivate static func withModel(_ body: @escaping @MainActor (AppModel) -> String?) -> String? {
        if Thread.isMainThread {
            return MainActor.assumeIsolated {
                guard let model = AppRuntime.model else { return "Jfred is not ready." }
                return body(model)
            }
        }
        return DispatchQueue.main.sync {
            MainActor.assumeIsolated {
                guard let model = AppRuntime.model else { return "Jfred is not ready." }
                return body(model)
            }
        }
    }

    fileprivate static func text(_ value: Any?) -> String {
        if let text = value as? String { return text }
        if let text = value as? NSString { return text as String }
        return ""
    }

    fileprivate static func flag(_ value: Any?, default defaultValue: Bool) -> Bool {
        if let number = value as? NSNumber { return number.boolValue }
        if let flag = value as? Bool { return flag }
        return defaultValue
    }
}
