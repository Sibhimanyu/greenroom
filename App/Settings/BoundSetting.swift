//
//  BoundSetting.swift
//  Greenroom
//
//  Ties one `@Published` property of an owner (the coordinator) to its `SavedSetting` declaration, with one line:
//
//      .bind(SavedSettings.cuesEnabled, \.cuesEnabled, \.$cuesEnabled)
//
//  From that line the property is SAVED whenever it changes (the publisher fires before the `didSet` body, so a
//  save still comes first), EXPORTED into the settings file and IMPORTED from it by assigning through the
//  property, so every real `didSet` side effect still runs. The property loads with
//  `= SavedSettings.x.load(from: .standard)` where it is declared. docs/specs/saved-settings.md D11, D12.
//
//  Generic over the owner so the test target can bind a small class; Foundation and Combine only.
//
import Combine
import Foundation

struct BoundSetting<Owner: AnyObject> {
    let key: String
    /// Saves the property under its declared key whenever it changes. Keep the returned subscription alive.
    let observe: (Owner, UserDefaults) -> AnyCancellable
    /// Puts the property's value in the file field its declaration names (nothing when the setting stays on this Mac).
    let export: (Owner, inout SettingsTransfer) -> Void
    /// Assigns what the file carries, through the property. Nothing when the file lacks the field.
    let importFile: (SettingsTransfer, Owner) -> Void

    /// `adjust` is for the rare setting whose import has a rule of its own (a feature shelved in Release).
    static func bind<Value>(
        _ setting: SavedSetting<Value>,
        _ property: ReferenceWritableKeyPath<Owner, Value>,
        _ published: KeyPath<Owner, Published<Value>.Publisher>,
        importing adjust: @escaping (Value) -> Value = { $0 }
    ) -> BoundSetting {
        let wire = setting.file.wire
        return BoundSetting(
            key: setting.key,
            observe: { owner, defaults in
                owner[keyPath: published].dropFirst().sink { setting.save($0, to: defaults) }
            },
            export: { owner, file in wire?.put(owner[keyPath: property], &file) },
            importFile: { file, owner in
                if let value = wire?.get(file) { owner[keyPath: property] = adjust(value) }
            })
    }
}
