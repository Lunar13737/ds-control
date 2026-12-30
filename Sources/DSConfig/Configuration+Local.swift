import Foundation

/// CFG-CORE · Local: what belongs to this Mac only and never goes in the shareable `config.json` — the deleted cards
/// (`trash`) and when each card was edited (`editedAt`). The page still sends them inside the configuration; the store
/// writes them to the `cards` section of `local.json` next to `config.json`, and reads them back from there. The other
/// sections (`memo`, `microphone`, `handoff`) are `LocalStore`'s.
///
/// An old `config.json` that still holds `trash` / `editedAt` is read as before; the next write moves them.
extension Configuration {
    /// Combos the user deleted (design 12.5), kept so they can be restored: trigger key → its Global and per-app actions.
    /// Design 14: a deleted user macro is kept here too, under `macros.user:<name>`, with its keys or its steps.
    package struct Trashed:Equatable {
        package var action:Action = .none;package var apps:[String:Action]=[:];package var keys:KeyPlan?;package var steps:[MacroStep]?
        package init(action:Action = .none,apps:[String:Action]=[:],keys:KeyPlan?=nil,steps:[MacroStep]?=nil) {self.action=action;self.apps=apps;self.keys=keys;self.steps=steps}
    }
    /// The top-level keys that live in `local.json`.
    package static let localKeys=["trash","editedAt"]
    package static func overlayCards(_ root:[String:JSON],into result:inout Self,app:Bool) throws {
            if let value=root["trash"] {
                guard !app else {throw Invalid("trash",L10n.t("app.config.local.trash.globalOnly.error"))}
                guard case .object(let fields)=value,fields.count<=64 else {throw Invalid("trash",L10n.t("app.config.local.trash.shape.error"))}
                for (text,value) in fields {
                    if text.hasPrefix("macros.user:") {
                        let macro=try object(value,"trash."+text,keys:["macro"])["macro"] ?? .null,at="trash."+text+".macro"
                        result.trash[text]=macro.fields?["steps"] != nil ? Trashed(steps:try macroSteps(macro,at)):Trashed(keys:try keyPlan(macro,at))
                        continue
                    }
                    let entry=try object(value,"trash."+text,keys:["action","apps"])
                    guard Bindings.Trigger(text) != nil,let id=entry["action"]?.text,let action=Action(rawValue:id) else {throw Invalid("trash."+text,L10n.t("app.config.local.trash.entry.error"))}
                    var apps:[String:Action]=[:]
                    for (bundle,value) in entry["apps"]?.fields ?? [:] {
                        guard let id=value.text,let action=Action(rawValue:id) else {throw Invalid("trash."+text+".apps."+bundle,L10n.t("app.config.local.trash.action.error"))}
                        apps[bundle]=action
                    }
                    result.trash[text]=Trashed(action:action,apps:apps)
                }
            }
            if let value=root["editedAt"] {
                guard !app else {throw Invalid("editedAt",L10n.t("app.config.local.editedAt.globalOnly.error"))}
                guard case .object(let fields)=value,fields.count<=512 else {throw Invalid("editedAt",L10n.t("app.config.local.editedAt.shape.error"))}
                for (path,value) in fields {
                    guard case .number(let literal)=value,let seconds=Int(literal),seconds>=0 else {throw Invalid("editedAt."+path,L10n.t("app.config.local.editedAt.seconds.error"))}
                    result.editedAt[path]=seconds
                }
            }
    }
    package static func writeCards(_ c:Self,into root:inout [String:Any],schema:Int=writtenSchema) {
        if !c.trash.isEmpty {root["trash"]=c.trash.mapValues {entry -> [String:Any] in
            if let keys=entry.keys {let (field,value)=keysField(keys,schema:schema);return ["macro":[field:value,"mode":keys.mode.rawValue]]}
            if let steps=entry.steps {return ["macro":["steps":steps.map(Self.object)]]}
            return entry.apps.isEmpty ? ["action":entry.action.rawValue]:["action":entry.action.rawValue,"apps":entry.apps.mapValues(\.rawValue)]}}
        if !c.editedAt.isEmpty {root["editedAt"]=c.editedAt}
    }

    // MARK: local.json

    package static let localFile="local.json"
    package static let localMaxBytes=256*1024
    /// The sections `local.json` may have, and how each is checked. A section not listed is kept as it is (for a later
    /// version) but must still be JSON.
    package static let localSections:[String:(JSON,String) throws -> Void]=[
        "cards":{value,path in _ = try object(value,path,keys:Set(localKeys))},
        "memo":{value,path in
            let fields=try object(value,path,keys:["folder","repositories","tidy"])
            if let folder=fields["folder"] {_ = try localText(folder,path+".folder",maxLength:1024)}
            // AC-COVER B10: 录完自动整理. On, and which Agent, take effect only once confirmed on the controller (the
            // App keeps what was confirmed elsewhere, `ConfirmedValues`); the instructions may run over several lines.
            if let tidy=fields["tidy"] {
                let t=try object(tidy,path+".tidy",keys:["enabled","agent","model","effort","instructions"])
                if let enabled=t["enabled"] {_ = try bool(enabled,path+".tidy.enabled")}
                if let agent=t["agent"] {_ = try choice(agent,path+".tidy.agent",memoTidyAgents)}
                if let model=t["model"] {
                    let s=try localText(model,path+".tidy.model",maxLength:memoTidyModelBytes)
                    guard validMemoTidyModel(s) else {throw Invalid(path+".tidy.model",L10n.t("app.config.local.memo.tidyModel.error"))}
                }
                if let effort=t["effort"] {_ = try choice(effort,path+".tidy.effort",memoTidyEfforts)}
                if let instructions=t["instructions"] {_ = try localText(instructions,path+".tidy.instructions",maxLength:memoTidyInstructionsBytes,lines:true)}
            }
            if let list=fields["repositories"] {
                guard case .array(let items)=list,items.count<=64 else {throw Invalid(path+".repositories",L10n.t("app.config.local.memo.repositories.error"))}
                for (index,item) in items.enumerated() {
                    let entry=try object(item,path+".repositories.\(index)",keys:["id","kind","host","path"])
                    for key in ["id","kind","host","path"] {
                        guard let value=entry[key] else {throw Invalid(path+".repositories.\(index)."+key,L10n.t("app.config.local.memo.missing.error"))}
                        _ = try localText(value,path+".repositories.\(index)."+key,maxLength:500)
                    }
                }
            }
        },
        "triggerCalibration":{value,path in try TriggerCalibrationCheck.check(value,path)},   // CFG-TRIGGER
        "microphone":{value,path in
            let fields=try object(value,path,keys:["fallback","quiet"])
            if let fallback=fields["fallback"] {_ = try localText(fallback,path+".fallback",maxLength:256)}
            // The microphones `dictation.micNotice` no longer speaks of (`MicrophoneNotice`), by the system's id.
            if let quiet=fields["quiet"] {
                guard case .array(let ids)=quiet,ids.count<=64 else {throw Invalid(path+".quiet",L10n.t("app.config.local.quiet.error"))}
                for (index,id) in ids.enumerated() {_ = try localText(id,path+".quiet.\(index)",maxLength:256)}
            }
        },
        // HARNESS: which Agent AIDA is, and each Agent's model and effort for it (`AidaSettings`); `place` is Windows' window.
        "aida":{value,path in
            let fields=try object(value,path,keys:["place","agent","options"])
            if let place=fields["place"] {_ = try localText(place,path+".place",maxLength:64)}
            if let agent=fields["agent"] {_ = try choice(agent,path+".agent",memoTidyAgents)}
            if let options=fields["options"] {
                for (agent,value) in try object(options,path+".options",keys:Set(memoTidyAgents)) {
                    let at=path+".options."+agent,chosen=try object(value,at,keys:["model","effort"])
                    if let model=chosen["model"] {
                        guard validMemoTidyModel(try localText(model,at+".model",maxLength:memoTidyModelBytes)) else {throw Invalid(at+".model",L10n.t("app.config.local.memo.tidyModel.error"))}
                    }
                    if let effort=chosen["effort"] {_ = try choice(effort,at+".effort",memoTidyEfforts)}
                }
            }
        },
        "handoff":{value,path in
            let fields=try object(value,path,keys:["edge","host","computers"])
            if let edge=fields["edge"] {_ = try choice(edge,path+".edge",["none","left","right","top","bottom"])}
            if let host=fields["host"] {_ = try localText(host,path+".host",maxLength:253)}
            // HOP-WHEEL: name, symbol and place of each computer, by address (`HopComputer`).
            if let computers=fields["computers"] {
                guard case .object(let entries)=computers,entries.count<=64,entries.keys.allSatisfy({$0.utf8.count<=253}) else {throw Invalid(path+".computers",L10n.t("app.config.local.computers.error"))}
                for (key,value) in entries {
                    let at=path+".computers."+key,fields=try object(value,at,keys:["name","symbol","slot","seen"])
                    if let name=fields["name"] {guard HopComputer.validName(try localText(name,at+".name",maxLength:128)) else {throw Invalid(at+".name",L10n.t("app.config.local.computers.error"))}}
                    if let symbol=fields["symbol"] {guard WheelSymbols.names.contains(try localText(symbol,at+".symbol",maxLength:64)) else {throw Invalid(at+".symbol",L10n.t("app.config.local.computers.error"))}}
                    if let slot=fields["slot"] {_ = try choice(slot,at+".slot",WheelSlot.allCases.map(\.rawValue))}
                    if let seen=fields["seen"] {_ = try localText(seen,at+".seen",maxLength:128)}
                }
            }
        },
    ]
    /// The Agents that can tidy a note once it is recorded (`MemoTidyAgents` finds each one's command).
    package static let memoTidyAgents=["claude","codex","zcode","deepseek"]
    package static let memoTidyModelBytes=120
    package static let memoTidyEfforts=["off","minimal","low","medium","high","xhigh","max","ultra"]
    package static let memoTidyInstructionsBytes=4000
    /// Safe model identifier (`[A-Za-z0-9._:/@-]`, never starting with `-` so it cannot be read as a CLI flag).
    package static func validMemoTidyModel(_ text:String) -> Bool {
        guard !text.isEmpty,text.utf8.count<=memoTidyModelBytes,!text.hasPrefix("-") else {return false}
        return text.unicodeScalars.allSatisfy {scalar in
            let v=scalar.value
            return (v>=0x30 && v<=0x39) || (v>=0x41 && v<=0x5a) || (v>=0x61 && v<=0x7a)
                || v==0x2d || v==0x2e || v==0x2f || v==0x3a || v==0x40 || v==0x5f
        }
    }
    /// A string of at most `maxLength` UTF-8 bytes without control characters (`lines`: line breaks and tabs allowed).
    private static func localText(_ value:JSON,_ path:String,maxLength:Int,lines:Bool=false) throws -> String {
        let allowed:Set<UInt32>=lines ? [0x09,0x0a]:[]
        guard let text=value.text,text.utf8.count<=maxLength,!text.unicodeScalars.contains(where:{($0.value<0x20 && !allowed.contains($0.value)) || $0.value==0x7f}) else {
            throw Invalid(path,L10n.t("app.config.local.text.error", ["maxLength": maxLength]))
        }
        return text
    }
    /// Checks `local.json` and returns its sections (empty when there is none).
    package static func localRoot(_ data:Data?) throws -> [String:JSON] {
        guard let data else {return [:]}
        guard data.count<=localMaxBytes else {throw Invalid("local",L10n.t("app.config.local.file.size.error"))}
        var parser=try Parser(data)
        guard case .object(let root)=try parser.parse() else {throw Invalid("local",L10n.t("app.config.local.file.shape.error"))}
        for (name,value) in root {
            if name == "schemaVersion" {guard case .number("1")=value else {throw Invalid("local.schemaVersion",L10n.t("app.config.local.schemaVersion.error"))};continue}
            try localSections[name]?(value,"local."+name)
        }
        return root
    }
    /// This configuration with the cards from `local.json`, unless it has its own (an old file not moved yet).
    package func withLocal(_ root:[String:JSON]) throws -> Configuration {
        guard trash.isEmpty,editedAt.isEmpty,let cards=root["cards"]?.fields,!cards.isEmpty else {return self}
        var result=self
        try Self.overlayCards(cards,into:&result,app:false)
        return result
    }
    /// The new `local.json`: the old one's other sections as they were, and this configuration's cards. nil when there
    /// is nothing to write (no file and no cards), so a store without cards never touches the file.
    package func localData(replacing old:Data?) -> Data? {
        var root=old.flatMap {StrictRead.object($0)} ?? [:]   // XP-103: the other sections' numbers written back as they were
        var cards:[String:Any]=[:]
        Self.writeCards(self,into:&cards)
        root["cards"]=cards.isEmpty ? nil:cards
        if old == nil,root.isEmpty {return nil}
        root["schemaVersion"]=1
        return try? JSONSerialization.data(withJSONObject:root,options:[.sortedKeys,.prettyPrinted])
    }
}
