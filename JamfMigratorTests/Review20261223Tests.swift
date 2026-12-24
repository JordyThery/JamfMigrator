import Foundation
import Testing
@testable import JamfMigrator
import JTKit

// Review of 23 December 2026. Made-up names and IDs; no network.

/// A computer group and a mobile device group with one name are told apart.
struct SameNamedDeviceGroupsTests {
    private let computerStaff = MappingCatalog.platformGroupKey(.computer, "Staff")
    private let mobileStaff = MappingCatalog.platformGroupKey(.mobile, "Staff")

    private func blueprint(_ groups: [String]) -> ObjectPayload {
        .json(["id": "B1", "name": "Baseline", "scope": ["deviceGroups": groups]])
    }

    private func inputs(dest: [ObjectRef], source: [ObjectRef],
                        planned: [String: Set<String>] = [:]) -> MigrationPlanner.ComparisonInputs {
        let lookups = MappingCatalog.platformGroupLookups(destination: dest, source: source)
        return MigrationPlanner.ComparisonInputs(
            destIdsByName: [platformGroupsKey: lookups.destIdsByName], destNamesById: [platformGroupsKey: lookups.destNamesById],
            sourceNamesById: [platformGroupsKey: lookups.sourceNamesById], plannedCreates: planned, secrets: [:],
            included: ["blueprints", "smartcomputergroups", "smartmobiledevicegroups"], mappings: TenantMappings())
    }

    @Test func theComputerGroupIsUsedWhenTheMobileGroupIsListedFirst() throws {
        let dest = [ObjectRef(id: "DEST-MOBILE", name: mobileStaff), ObjectRef(id: "DEST-COMPUTER", name: computerStaff)]
        let source = [ObjectRef(id: "SRC-MOBILE", name: mobileStaff), ObjectRef(id: "SRC-COMPUTER", name: computerStaff)]
        let plan = MigrationPlanner.compare(ObjectRegistry.type("blueprints")!, ref: ObjectRef(id: "B1", name: "Baseline"),
                                            sourcePayload: blueprint(["SRC-COMPUTER"]), destId: nil, destPayload: nil,
                                            inputs: inputs(dest: dest, source: source))
        #expect(plan.change == .create)
        let lookups = MappingCatalog.platformGroupLookups(destination: dest, source: source)
        var context = TransformContext()
        context.destIdsByName = [platformGroupsKey: lookups.destIdsByName]
        context.sourceNamesById = [platformGroupsKey: lookups.sourceNamesById]
        let outcome = ProTransformer.transform(type: ObjectRegistry.type("blueprints")!,
                                               json: ["id": "B1", "name": "Baseline", "scope": ["deviceGroups": ["SRC-COMPUTER"]]],
                                               context: context)
        guard case .write(let object) = outcome else { Issue.record("expected a write: \(outcome)"); return }
        let out = try #require(try JSONSerialization.jsonObject(with: object.body) as? [String: Any])
        #expect((out["scope"] as? [String: Any])?["deviceGroups"] as? [String] == ["DEST-COMPUTER"])
    }

    @Test func aMobileGroupOfTheSameNameIsNotAPlannedComputerGroup() {
        // the run creates computer group "Staff"; the destination has only a mobile "Staff"
        let dest = [ObjectRef(id: "DEST-MOBILE", name: mobileStaff)]
        let source = [ObjectRef(id: "SRC-COMPUTER", name: computerStaff)]
        let plan = MigrationPlanner.compare(ObjectRegistry.type("blueprints")!, ref: ObjectRef(id: "B1", name: "Baseline"),
                                            sourcePayload: blueprint(["SRC-COMPUTER"]), destId: nil, destPayload: nil,
                                            inputs: inputs(dest: dest, source: source, planned: ["smartcomputergroups": ["Staff"]]))
        #expect(plan.change == .create)
        #expect(plan.plannedDependencies == [PlannedDependency(typeKey: "smartcomputergroups", name: "Staff")])
    }

    @Test func twoDestinationGroupsOfOneKindAndNameBlock() {
        let dest = [ObjectRef(id: "DEST-1", name: computerStaff), ObjectRef(id: "DEST-2", name: computerStaff)]
        let source = [ObjectRef(id: "SRC-COMPUTER", name: computerStaff)]
        let plan = MigrationPlanner.compare(ObjectRegistry.type("blueprints")!, ref: ObjectRef(id: "B1", name: "Baseline"),
                                            sourcePayload: blueprint(["SRC-COMPUTER"]), destId: nil, destPayload: nil,
                                            inputs: inputs(dest: dest, source: source))
        if case .blocked = plan.change {} else { Issue.record("expected Blocked, got \(plan.change)") }
    }
}

private func write(_ outcome: TransformOutcome) throws -> TransformedObject {
    guard case .write(let object) = outcome else {
        Issue.record("expected a write, got \(outcome)")
        throw CancellationError()
    }
    return object
}

private func json(_ object: TransformedObject) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: object.body) as? [String: Any])
}

private func isBlocked(_ outcome: TransformOutcome) -> String? {
    if case .blocked(let reason) = outcome { return reason }
    return nil
}

struct ReviewTransformTests {
    @Test func enrollmentCustomizationWarnsAboutPanesAndDropsTheIconAddress() throws {
        let source: [String: Any] = ["id": "6", "displayName": "Welcome", "siteId": "-1",
                                     "enrollmentCustomizationBrandingSettings": ["textColor": "000000",
                                                                                 "iconUrl": "https://source.example/api/v2/enrollment-customizations/images/3"]]
        let object = try write(ProTransformer.transform(type: ObjectRegistry.type("enrollmentcustomizations")!, json: source,
                                                        context: TransformContext()))
        let branding = try json(object)["enrollmentCustomizationBrandingSettings"] as? [String: Any]
        #expect(branding?["iconUrl"] as? String == "")
        #expect(branding?["textColor"] as? String == "000000")
        #expect(object.warnings.contains("The branding image isn’t copied; upload it again on the destination."))
        #expect(object.warnings.contains("Panes (single sign-on, LDAP and text) aren’t copied; add them on the destination."))
    }

    @Test func aPolicyWithADiskEncryptionConfigurationIsBlocked() {
        let xml = "<policy><general><id>10</id><name>FileVault</name></general><disk_encryption><action>apply</action><disk_encryption_configuration_id>3</disk_encryption_configuration_id><remediate_disk_encryption_configuration_id>0</remediate_disk_encryption_configuration_id></disk_encryption></policy>"
        let outcome = ClassicTransformer.transform(type: ObjectRegistry.type("policies")!, xml: xml, context: TransformContext())
        #expect(isBlocked(outcome) == ClassicTransformer.diskEncryptionConfigurationReason)
        let none = "<policy><general><id>10</id><name>Other</name></general><disk_encryption><action>none</action><disk_encryption_configuration_id>0</disk_encryption_configuration_id></disk_encryption></policy>"
        #expect(isBlocked(ClassicTransformer.transform(type: ObjectRegistry.type("policies")!, xml: none, context: TransformContext())) == nil)
    }

    @Test func anAccountsLDAPServerIsMatchedByName() throws {
        var context = TransformContext()
        context.sourceNamesById = ["ldapservers": ["4": "Corp AD"]]
        context.destIdsByName = ["ldapservers": ["Corp AD": "9"]]
        let account: [String: Any] = ["id": "2", "username": "jdoe", "ldapServerId": 4, "privilegeLevel": "CUSTOM", "siteId": -1]
        let object = try write(ProTransformer.transform(type: ObjectRegistry.type("jamfusers")!, json: account, context: context))
        #expect(try json(object)["ldapServerId"] as? Int == 9)
        #expect(object.warnings.contains { $0.hasPrefix("Custom privileges aren’t in the Jamf Pro API") })
        // not on the destination: Blocked
        context.destIdsByName = ["ldapservers": [:]]
        #expect(isBlocked(ProTransformer.transform(type: ObjectRegistry.type("jamfusers")!, json: account, context: context)) != nil)
        #expect(ObjectRegistry.type("jamfusers")!.dependencies.contains("ldapservers"))
    }

    @Test func distributionPointBackupAndPasswords() throws {
        var context = TransformContext()
        context.sourceNamesById = ["distributionpoints": ["5": "Backup DP"]]
        context.destIdsByName = ["distributionpoints": ["Backup DP": "12"]]
        let point: [String: Any] = ["id": "4", "name": "Main DP", "backupDistributionPointId": "5"]
        let created = try write(ProTransformer.transform(type: ObjectRegistry.type("distributionpoints")!, json: point, context: context))
        #expect(try json(created)["backupDistributionPointId"] as? String == "12")
        #expect(created.updateBlockReason == nil)
        context.action = .update(destId: "7")
        let updated = try write(ProTransformer.transform(type: ObjectRegistry.type("distributionpoints")!, json: point, context: context))
        #expect(updated.updateBlockReason != nil)
        context.secrets = ["fsrw": "rw-secret", "fsro": "ro-secret"]
        let withSecrets = try write(ProTransformer.transform(type: ObjectRegistry.type("distributionpoints")!, json: point, context: context))
        #expect(withSecrets.updateBlockReason == nil)
        var ssh = point
        ssh["sshUsername"] = "jamf"
        #expect(try write(ProTransformer.transform(type: ObjectRegistry.type("distributionpoints")!, json: ssh, context: context)).updateBlockReason != nil)
        context.destIdsByName = [:]
        let unmapped = try write(ProTransformer.transform(type: ObjectRegistry.type("distributionpoints")!, json: point, context: context))
        #expect(try json(unmapped)["backupDistributionPointId"] == nil)
    }

    @Test func smtpIsSentAsMergePatch() throws {
        let object = try write(ProTransformer.transform(type: ObjectRegistry.type("smtpserver")!, json: ["enabled": false],
                                                        context: TransformContext()))
        #expect(object.contentType == "application/merge-patch+json")
    }

    @Test func preStageDeviceNamesLoseTheirIds() throws {
        let source: [String: Any] = ["id": "1", "displayName": "iPads", "versionLock": 1,
                                     "names": ["assignNamesUsing": "List of Names",
                                               "prestageDeviceNames": [["id": "31", "deviceName": "iPad-01", "used": true]]]]
        let object = try write(ProTransformer.transform(type: ObjectRegistry.type("mobiledeviceprestages")!, json: source,
                                                        context: TransformContext()))
        let names = try json(object)["names"] as? [String: Any]
        #expect(names?["prestageDeviceNames"] as? [[String: String]] == [["deviceName": "iPad-01"]])
    }

    @Test func aPatchTitlesMissingSiteIsWarned() throws {
        var context = TransformContext()
        context.sourceNamesById = ["sites": ["2": "HQ"]]
        let title: [String: Any] = ["id": "3", "displayName": "Chrome", "siteId": "2", "categoryId": "-1", "softwareTitleNameId": "0BC", "patchSourceName": "Jamf"]
        let object = try write(ProTransformer.transform(type: ObjectRegistry.type("patchsoftwaretitles")!, json: title, context: context))
        #expect(object.warnings.contains("The site doesn’t exist on the destination; the object is written without one."))
        let noSite: [String: Any] = ["id": "3", "displayName": "Chrome", "siteId": "-1", "siteName": "None", "categoryId": "-1", "softwareTitleNameId": "0BC", "patchSourceName": "Jamf"]
        let quiet = try write(ProTransformer.transform(type: ObjectRegistry.type("patchsoftwaretitles")!, json: noSite, context: context))
        #expect(!quiet.warnings.contains { $0.contains("site") })
    }
}

/// The distribution point Update check reads the v1 schema's fields.
struct DistributionPointPasswordFieldTests {
    private let type = ObjectRegistry.type("distributionpoints")!

    private func updateBlock(_ point: [String: Any], secrets: [String: String]) throws -> String? {
        var context = TransformContext()
        context.action = .update(destId: "7")
        context.secrets = secrets
        return try write(ProTransformer.transform(type: type, json: point, context: context)).updateBlockReason
    }

    @Test func anHTTPSUsernameAndPasswordBlocksTheUpdate() throws {
        let point: [String: Any] = ["id": "4", "name": "Main DP", "fileSharingConnectionType": "SMB",
                                    "httpsEnabled": true, "httpsSecurityType": "USERNAME_PASSWORD", "httpsUsername": "reader"]
        let reason = try updateBlock(point, secrets: ["fsrw": "rw-secret", "fsro": "ro-secret"])
        #expect(reason?.contains("HTTPS or SSH password") == true)
    }

    @Test func aPointWithoutAFileShareNeedsNoFileSharePasswords() throws {
        let point: [String: Any] = ["id": "4", "name": "HTTPS DP", "fileSharingConnectionType": "NONE",
                                    "httpsEnabled": true, "httpsSecurityType": "NONE"]
        #expect(try updateBlock(point, secrets: [:]) == nil)
        var share = point
        share["fileSharingConnectionType"] = "SMB"
        #expect(try updateBlock(share, secrets: [:]) != nil)
    }
}

/// An enrollment customization Update keeps the destination's own image.
struct EnrollmentCustomizationImageTests {
    private let type = ObjectRegistry.type("enrollmentcustomizations")!
    private func customization(_ icon: String, color: String = "000000") -> [String: Any] {
        ["id": "6", "displayName": "Welcome", "description": "", "siteId": "-1",
         "enrollmentCustomizationBrandingSettings": ["textColor": color, "iconUrl": icon]]
    }

    @Test func anUpdateSendsTheDestinationsImageAddress() throws {
        let destIcon = "https://dest.example/api/v2/enrollment-customizations/images/8"
        var context = TransformContext()
        context.action = .update(destId: "11")
        context.destBrandingIconUrl = destIcon
        let object = try write(ProTransformer.transform(type: type, json: customization("https://source.example/api/v2/enrollment-customizations/images/3"),
                                                        context: context))
        let branding = try json(object)["enrollmentCustomizationBrandingSettings"] as? [String: Any]
        #expect(branding?["iconUrl"] as? String == destIcon)
        #expect(!object.warnings.contains { $0.hasPrefix("The branding image") })
    }

    @Test func onlyTheImageAddressDifferingIsUnchanged() {
        let inputs = MigrationPlanner.ComparisonInputs(destIdsByName: [:], destNamesById: [:], sourceNamesById: [:],
                                                       plannedCreates: [:], secrets: [:], included: [type.key],
                                                       mappings: TenantMappings())
        let unchanged = MigrationPlanner.compare(type, ref: ObjectRef(id: "6", name: "Welcome"),
                                                 sourcePayload: .json(customization("https://source.example/images/3")),
                                                 destId: "11", destPayload: .json(customization("https://dest.example/images/8")),
                                                 inputs: inputs)
        #expect(unchanged.change == .unchanged(destId: "11"))
        let updated = MigrationPlanner.compare(type, ref: ObjectRef(id: "6", name: "Welcome"),
                                               sourcePayload: .json(customization("https://source.example/images/3", color: "FFFFFF")),
                                               destId: "11", destPayload: .json(customization("https://dest.example/images/8")),
                                               inputs: inputs)
        #expect(updated.change == .update(destId: "11"))
    }
}

/// Wipe's Confirm step says on screen which gate is still to do.
struct WipeGateLineTests {
    private func deletePlan() -> MigrationPlan {
        MigrationPlan(mode: .delete, entries: [ObjectPlan(typeKey: "categories", objectId: "1", name: "Alpha", change: .delete)],
                      typeKeys: ["categories"])
    }

    @Test func withoutAPreviewThePreviewComesFirst() {
        #expect(WipeWizard.firstUnmetGate(plan: nil, backup: nil, backupSkipped: false) == "Finish the preview first.")
        let copy = MigrationPlan(mode: .copy, entries: [], typeKeys: [])
        #expect(WipeWizard.firstUnmetGate(plan: copy, backup: nil, backupSkipped: true) == "Finish the preview first.")
    }

    @Test func theBackupMustBeForThisPreview() {
        let plan = deletePlan()
        #expect(WipeWizard.firstUnmetGate(plan: plan, backup: nil, backupSkipped: false)
                == "Make a backup of this preview first, or skip it.")
        let other = BackupResult(root: URL(fileURLWithPath: "/tmp"), typeKeys: ["categories"], planId: UUID())
        #expect(WipeWizard.firstUnmetGate(plan: plan, backup: other, backupSkipped: false)
                == "Make a backup of this preview first, or skip it.")
    }

    @Test func aBackupOrItsSkipLeavesNoGateLine() {
        // the name has its own line under the field, so it isn't said twice
        let plan = deletePlan()
        let backup = BackupResult(root: URL(fileURLWithPath: "/tmp"), typeKeys: ["categories"], planId: plan.id)
        #expect(WipeWizard.firstUnmetGate(plan: plan, backup: backup, backupSkipped: false) == nil)
        #expect(WipeWizard.firstUnmetGate(plan: plan, backup: nil, backupSkipped: true) == nil)
    }

    @Test func theNameMustMatchExactly() {
        #expect(WipeWizard.nameMatches("Test", tenantName: "Test"))
        #expect(!WipeWizard.nameMatches("test", tenantName: "Test"))
        #expect(!WipeWizard.nameMatches(" Test", tenantName: "Test"))
        #expect(!WipeWizard.nameMatches("Test", tenantName: nil))
    }
}


/// The delete-mode banner's white text is readable, and the main window
/// is taller than the sheets it shows.
@MainActor
struct BannerAndWindowTests {
    /// WCAG relative luminance of an sRGB colour.
    private func luminance(_ rgb: (red: Double, green: Double, blue: Double)) -> Double {
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(rgb.red) + 0.7152 * linear(rgb.green) + 0.0722 * linear(rgb.blue)
    }

    @Test("White text on the delete-mode banner is at least 4.5:1")
    func bannerContrast() {
        let ratio = (1.0 + 0.05) / (luminance(DeleteModeBanner.backgroundRGB) + 0.05)
        #expect(ratio >= 4.5, "\(ratio)")
    }

    @Test("The main window's minimum height is taller than the Clone Tenant and Wipe Tenant sheets")
    func windowMinimumHeight() {
        #expect(ContentView.minimumHeight >= 560)
        #expect(ContentView.minimumHeight > 500)
    }
}
