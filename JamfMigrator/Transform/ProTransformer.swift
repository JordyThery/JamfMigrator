//
//  ProTransformer.swift
//  JamfMigrator
//
//  Per-type rewriting of Jamf Pro API JSON payloads before they are written
//  to the destination.
//

import Foundation

enum ProTransformer {

    /// Rewrites a source object's Pro JSON for the destination.
    static func transform(type: ObjectType, json: [String: Any], context: TransformContext) -> TransformOutcome {
        var out = json
        var warnings = [String]()
        var patchSubscription: PatchSubscription? = nil
        var updateBlockReason: String? = nil
        let isUpdate: Bool
        if case .update = context.action { isUpdate = true } else { isUpdate = false }

        out["id"] = nil
        // drop JSON nulls so they don't overwrite destination defaults
        for (key, value) in out where value is NSNull {
            out[key] = nil
        }

        // settings singletons copy as they are, except onboarding's references
        // and SSO's switches; their secrets never leave the source
        if case .singleton = type.listShape {
            for secret in type.secretFields {
                warnings.append("The \(secret) isn’t returned by the API and must be re-entered on the destination.")
            }
            if type.key == "onboarding" {
                // items point at source objects by id: each one is matched
                // by name on the destination, or the whole setting is Blocked
                var items = [[String: Any]]()
                for item in out["onboardingItems"] as? [[String: Any]] ?? [] {
                    let kind = "\(item["selfServiceEntityType"] ?? "")"
                    let sourceId = "\(item["entityId"] ?? "")"
                    guard let typeKey = onboardingTypeKey(kind),
                          let name = (item["entityName"] as? String).flatMap({ $0.isEmpty ? nil : $0 })
                            ?? context.sourceName(typeKey, id: sourceId),
                          let destId = context.destId(typeKey, named: name) else {
                        let label = (item["entityName"] as? String) ?? "with id \(sourceId)"
                        if let typeKey = onboardingTypeKey(kind), let reason = context.unreadableLists[typeKey] {
                            let list = ObjectRegistry.type(typeKey)?.displayName ?? typeKey
                            return .blocked(reason: "The onboarding item “\(label)” can’t be matched: the list of \(list) couldn’t be read (\(reason))")
                        }
                        return .blocked(reason: "The onboarding item “\(label)” isn’t on the destination; migrate it first, or remove it from onboarding on the source.")
                    }
                    items.append(["entityId": destId, "selfServiceEntityType": kind,
                                  "priority": item["priority"] ?? items.count + 1])
                }
                if out["onboardingItems"] != nil { out["onboardingItems"] = items }
            }
            if type.key == "sso" {
                // the destination has none of the source's certificates or
                // identity provider: a switch that is off there stays off
                var keptOff = [String]()
                for (key, value) in out where key.lowercased().hasSuffix("enabled") && value as? Bool == true
                    && !context.destEnabledFlags.contains(key) {
                    out[key] = false
                    keptOff.append(key)
                }
                // switches already on at the destination: its working
                // configuration is replaced by the source's settings
                if !context.destEnabledFlags.isEmpty {
                    warnings.append("Single sign-on is on at the destination; this copy replaces its settings there with the source’s.")
                }
                if !keptOff.isEmpty {
                    warnings.append("Single sign-on stays off on the destination (\(keptOff.sorted().joined(separator: ", "))); switch it on there once its identity provider and certificates are set up.")
                }
            }
            do {
                let body = try JSONSerialization.data(withJSONObject: out, options: [.sortedKeys])
                // Jamf's reference lists only merge-patch for the SMTP server's PUT
                let contentType = type.key == "smtpserver" ? "application/merge-patch+json" : "application/json"
                return .write(TransformedObject(body: body, contentType: contentType, warnings: warnings))
            } catch {
                return .blocked(reason: "The payload couldn’t be encoded: \(error.localizedDescription)")
            }
        }

        switch type.key {
        case "categories", "buildings", "departments", "mobiledeviceextensionattributes":
            break

        case "computerextensionattributes":
            if out["description"] as? String == "Extension Attribute provided by JAMF Nation patch service" {
                return .blocked(reason: "Patch extension attributes aren’t migrated.")
            }

        case "scripts":
            remapCategory(&out, context: context, warnings: &warnings)

        case "packages":
            remapCategory(&out, context: context, warnings: &warnings)
            // the destination computes its own hashes; records point at files
            // that must already exist on its distribution points
            for field in ["md5", "sha256", "hashType", "hashValue", "size", "cloudTransferStatus"] {
                out[field] = nil
            }

        case "distributionpoints":
            // the API never returns these; field names per the v1 schema
            // (not exercised live — the test tenants have no file shares)
            if let readWrite = context.secrets["fsrw"] { out["readWritePassword"] = readWrite }
            if let readOnly = context.secrets["fsro"] { out["readOnlyPassword"] = readOnly }
            if context.secrets["fsrw"] == nil || context.secrets["fsro"] == nil {
                warnings.append("File-share passwords aren’t returned by the API; set them in Settings › Secrets or on the destination.")
            }
            // an Update is a full PUT: a password it leaves out may be cleared
            // (WATCHLIST, "Passwords left out of an Update"), so it is only
            // written when every password it needs is known
            // (v1 schema: `httpsSecurityType` USERNAME_PASSWORD; the file-share
            // passwords are needed only for an AFP or SMB share)
            let usesHTTPSPassword = "\(out["httpsSecurityType"] ?? "")".uppercased() == "USERNAME_PASSWORD"
                || out["httpsUsernamePasswordRequired"] as? Bool == true
            let usesSSHPassword = !((out["sshUsername"] as? String) ?? "").isEmpty
            let usesFileShare = "\(out["fileSharingConnectionType"] ?? "")".uppercased() != "NONE"
            let missesFileSharePasswords = usesFileShare && (context.secrets["fsrw"] == nil || context.secrets["fsro"] == nil)
            if isUpdate && (missesFileSharePasswords || usesHTTPSPassword || usesSSHPassword) {
                updateBlockReason = usesHTTPSPassword || usesSSHPassword
                    ? "This distribution point uses an HTTPS or SSH password, which Jamf Pro doesn’t return; updating it could clear that password, so change it in Jamf Pro."
                    : "Set the file-share passwords in Settings › Secrets; updating without them could clear the passwords on the destination."
            }
            // the backup points at another distribution point by the source's id
            if let backup = out["backupDistributionPointId"].map({ "\($0)" }), !backup.isEmpty, backup != "-1", backup != "0" {
                if let name = context.sourceName(type.key, id: backup), let destBackup = context.destId(type.key, named: name) {
                    out["backupDistributionPointId"] = destBackup
                } else {
                    out["backupDistributionPointId"] = nil
                    warnings.append("The backup distribution point isn’t on the destination; the distribution point is written without one.")
                }
            }

        case "jamfusers":
            // `plainPassword` is write-only: never returned, never sent
            out["plainPassword"] = nil
            remapSite(&out, context: context, warnings: &warnings)
            // a directory account names its LDAP server by the source's id
            let ldapId = out["ldapServerId"].map { "\($0)" } ?? ""
            if !ldapId.isEmpty, ldapId != "-1", ldapId != "0", ldapId != "<null>" {
                guard let name = context.sourceName("ldapservers", id: ldapId),
                      let destLdapId = context.destId("ldapservers", named: name) else {
                    return .blocked(reason: "The account’s LDAP server doesn’t exist on the destination.")
                }
                out["ldapServerId"] = Int(destLdapId) ?? destLdapId
            }
            // a Custom privilege set isn't in the Jamf Pro API: only its name would arrive
            if (out["privilegeLevel"] as? String)?.uppercased() == "CUSTOM" {
                warnings.append("Custom privileges aren’t in the Jamf Pro API; set this account’s privileges on the destination.")
            }
            warnings.append("Account passwords aren’t returned by the API; new local accounts need one set on the destination.")

        case "smartcomputergroups", "smartmobiledevicegroups":
            remapSite(&out, context: context, warnings: &warnings)

        case "staticcomputergroups", "staticmobiledevicegroups":
            remapSite(&out, context: context, warnings: &warnings)
            // members are inventory records, which are not migrated
            for field in ["assignments", "computerIds", "mobileDeviceIds", "assignedIds"] {
                out[field] = nil
            }
            // Jamf answers 500 to a computer static group create without a
            // member list, so a new group gets an empty one.
            // Never on an update: that would empty the destination's members.
            if type.key == "staticcomputergroups", case .create = context.action {
                out["assignments"] = [String]()
            }
            if case .create = context.action {
                warnings.append("Static group members are inventory records and aren’t copied; the group is created empty.")
            } else {
                warnings.append("Static group members are inventory records and aren’t copied; the destination group keeps its members.")
            }

        case "advancedmobiledevicesearches":
            remapSite(&out, context: context, warnings: &warnings)

        case "patchsoftwaretitles":
            // softwareTitleId is the source tenant's row id for the title, so
            // it never transfers: a create subscribes the destination by name
            // id and patch source first, and an update keeps the destination's
            let nameId = out["softwareTitleNameId"] as? String ?? ""
            let sourceName = out["patchSourceName"] as? String ?? ""
            guard !nameId.isEmpty, !sourceName.isEmpty else {
                return .blocked(reason: "The patch title’s name id or patch source is missing.")
            }
            patchSubscription = PatchSubscription(nameId: nameId, sourceName: sourceName,
                                                  displayName: out["displayName"] as? String ?? "")
            for readOnlyField in ["softwareTitleId", "softwareTitleNameId", "softwareTitleName", "softwareTitlePublisher",
                                  "jamfOfficial", "patchSourceName", "patchSourceEnabled"] {
                out[readOnlyField] = nil
            }
            // detail payloads may carry ids only — resolve names through the
            // source lookups before matching on the destination
            var categoryName = out["categoryName"] as? String
            if categoryName?.isEmpty != false {
                categoryName = context.sourceName("categories", id: "\(out["categoryId"] ?? "")")
            }
            if let categoryName, let destCategoryId = context.destId("categories", named: categoryName) {
                out["categoryId"] = destCategoryId
            } else {
                out["categoryId"] = "-1"
                if let categoryName {
                    warnings.append("Category “\(categoryName)” doesn’t exist on the destination; the object is written without one.")
                }
            }
            out["categoryName"] = nil
            var siteName = out["siteName"] as? String
            if siteName?.isEmpty != false {
                siteName = context.sourceName("sites", id: "\(out["siteId"] ?? "")")
            }
            let destSiteId = siteName.flatMap { context.destId("sites", named: $0) }
            let sourceSiteId = "\(out["siteId"] ?? "")"
            if destSiteId == nil, !["", "-1", "<null>"].contains(sourceSiteId), let siteName, !siteName.isEmpty {
                warnings.append("The site doesn’t exist on the destination; the object is written without one.")
            }
            out["siteId"] = destSiteId ?? "-1"
            out["siteName"] = nil
            var updatedPackages = [[String: String]]()
            for package in out["packages"] as? [[String: Any]] ?? [] {
                let packageName = package["packageName"] as? String
                    ?? (package["packageId"] as? String).flatMap { context.sourceName("packages", id: $0) }
                    ?? ""
                if let destPackageId = context.destId("packages", named: packageName) {
                    updatedPackages.append(["packageId": destPackageId, "version": "\(package["version"] ?? "")"])
                } else {
                    warnings.append("Patch package “\(packageName)” doesn’t exist on the destination and is left out.")
                }
            }
            out["packages"] = updatedPackages

        case "appinstallers":
            for readOnlyField in ["titleAvailableInAis", "selectedVersion", "latestAvailableVersion", "versionRemoved"] {
                out[readOnlyField] = nil
            }
            // detail payloads carry categoryId and siteId only: resolve them
            // through the source lookups, and say so when one can't be kept
            remapCategory(&out, context: context, warnings: &warnings)
            out["categoryName"] = nil
            remapSite(&out, context: context, warnings: &warnings)
            out["siteName"] = nil

            let smartGroupId = "\(out["smartGroupId"] ?? "")"
            // detail payloads carry only the id, not smartGroupName (verified
            // live 2026-10-04) — resolve the name through the source lookup
            var smartGroupName = out["smartGroupName"] as? String ?? ""
            if smartGroupName.isEmpty {
                smartGroupName = context.sourceName("smartcomputergroups", id: smartGroupId) ?? ""
            }
            out["smartGroupName"] = nil
            if !smartGroupId.isEmpty && smartGroupId != "-1" && smartGroupId != "<null>" {
                if let destGroupId = context.destId("smartcomputergroups", named: smartGroupName) {
                    out["smartGroupId"] = "\(destGroupId)"
                } else {
                    out["smartGroupId"] = nil
                    out["enabled"] = false
                    let groupLabel = smartGroupName.isEmpty ? "with id \(smartGroupId)" : "“\(smartGroupName)”"
                    warnings.append("Smart group \(groupLabel) doesn’t exist on the destination; the deployment is written without a scope and turned off.")
                }
            } else {
                // the server stores "no group" as -1; normalize absent to match
                out["smartGroupId"] = "-1"
            }
            if var selfService = out["selfServiceSettings"] as? [String: Any],
               let categories = selfService["categories"] as? [[String: Any]] {
                var updated = [[String: Any]]()
                for category in categories {
                    // detail payloads carry the category id only — resolve
                    // the name through the source lookup
                    var name = category["name"] as? String ?? ""
                    if name.isEmpty {
                        name = context.sourceName("categories", id: "\(category["id"] ?? "")") ?? ""
                    }
                    if let destCategoryId = context.destId("categories", named: name) {
                        updated.append(["id": destCategoryId, "featured": category["featured"] ?? false])
                    } else {
                        warnings.append("Self Service category “\(name)” doesn’t exist on the destination and is left out.")
                    }
                }
                selfService["categories"] = updated.isEmpty ? nil : updated
                out["selfServiceSettings"] = selfService
            }

        case "enrollmentcustomizations":
            remapSite(&out, context: context, warnings: &warnings)
            // the branding image's address is the source tenant's: never written
            // and not compared. The field is required, and an Update is a full
            // PUT: a Create sends it empty, an Update sends the destination's
            // own, so an image uploaded there by hand stays
            for key in ["enrollmentCustomizationBrandingSettings", "brandingSettings"] {
                guard var branding = out[key] as? [String: Any] else { continue }
                if let icon = branding["iconUrl"] as? String, !icon.isEmpty, context.destBrandingIconUrl?.isEmpty != false {
                    warnings.append("The branding image isn’t copied; upload it again on the destination.")
                }
                branding["iconUrl"] = isUpdate ? (context.destBrandingIconUrl ?? "") : ""
                out[key] = branding
            }
            // the panes live behind another endpoint the app doesn't copy
            warnings.append("Panes (single sign-on, LDAP and text) aren’t copied; add them on the destination.")

        case "computerprestages", "mobiledeviceprestages":
            return transformPreStage(type: type, source: out, context: context, warnings: &warnings)

        case "blueprints":
            return transformBlueprint(source: out, context: context, warnings: &warnings)

        case "compliancebenchmarks":
            return transformBenchmark(source: out, context: context, warnings: &warnings)

        default:
            return .blocked(reason: "\(type.displayName) aren’t supported by this version of the app.")
        }

        do {
            let body = try JSONSerialization.data(withJSONObject: out, options: [.sortedKeys])
            // patch titles are only ever PATCHed (a create subscribes first),
            // and that endpoint accepts nothing but merge-patch (HTTP 415
            // otherwise)
            let contentType = type.key == "patchsoftwaretitles" ? "application/merge-patch+json" : "application/json"
            return .write(TransformedObject(body: body, contentType: contentType, warnings: warnings,
                                            patchSubscription: patchSubscription, updateBlockReason: updateBlockReason))
        } catch {
            return .blocked(reason: "The payload couldn’t be encoded: \(error.localizedDescription)")
        }
    }

    /// The registry key an onboarding item's `selfServiceEntityType` points
    /// at; nil for a kind the app can't match by name.
    static func onboardingTypeKey(_ kind: String) -> String? {
        let kind = kind.uppercased()
        if kind.contains("PATCH") || kind.contains("EBOOK") { return nil }
        if kind.contains("APP_INSTALLER") { return "appinstallers" }
        if kind.contains("POLICY") { return "policies" }
        if kind.contains("CONFIG") || kind.contains("PROFILE") { return "osxconfigurationprofiles" }
        if kind.contains("MAC_APP") { return "macapplications" }
        return nil
    }

    /// An enrollment customization's branding image address.
    static func brandingIconUrl(in json: [String: Any]) -> String? {
        for key in ["enrollmentCustomizationBrandingSettings", "brandingSettings"] {
            if let icon = (json[key] as? [String: Any])?["iconUrl"] as? String { return icon }
        }
        return nil
    }

    /// The top-level switches that are on in a settings payload (for SSO:
    /// what the destination already has switched on).
    static func enabledFlags(in json: [String: Any]) -> Set<String> {
        Set(json.filter { $0.key.lowercased().hasSuffix("enabled") && $0.value as? Bool == true }.keys)
    }

    // MARK: PreStages

    private static func transformPreStage(type: ObjectType, source: [String: Any],
                                          context: TransformContext, warnings: inout [String]) -> TransformOutcome {
        var out = source
        let isUpdate: Bool
        if case .update = context.action { isUpdate = true } else { isUpdate = false }

        out["profileUuid"] = nil
        var updateBlockReasons = [String]()

        if type.key == "mobiledeviceprestages" {
            out["names"] = preStageNames(out["names"] as? [String: Any], context: context)
            // an update resets the quota's size while the quota is off, so
            // the size only counts when it is on
            if context.isForComparison, out["useStorageQuotaSize"] as? Bool != true {
                out["storageQuotaSizeMegabytes"] = nil
            }
        }

        // ADE instance: devices belong to each tenant's own token
        let adeId = "\(out["deviceEnrollmentProgramInstanceId"] ?? "")"
        if !adeId.isEmpty && adeId != "0" {
            if let mapped = context.mappings.adeInstances[adeId] {
                out["deviceEnrollmentProgramInstanceId"] = mapped
            } else {
                return .blocked(reason: "No ADE instance mapping is set; map one in the Clone Tenant wizard.")
            }
        }

        remapSite(&out, context: context, warnings: &warnings)
        if let enrollmentSiteId = out["enrollmentSiteId"] {
            var scratch: [String: Any] = ["siteId": enrollmentSiteId]
            remapSite(&scratch, context: context, warnings: &warnings)
            out["enrollmentSiteId"] = scratch["siteId"]
        }

        // nested blocks: the API REQUIRES id and versionLock — a POST sends
        // "-1"/0, a PUT echoes the destination's
        if var location = out["locationInformation"] as? [String: Any] {
            location["id"] = isUpdate ? (context.destPreStageIds["locationInformation"] ?? "-1") : "-1"
            remapNamedId(&location, idKey: "buildingId", lookupType: "buildings", label: "building", context: context, warnings: &warnings)
            remapNamedId(&location, idKey: "departmentId", lookupType: "departments", label: "department", context: context, warnings: &warnings)
            location["versionLock"] = isUpdate ? (context.destVersionLocks["locationInformation"] ?? 0) : 0
            out["locationInformation"] = location
        }
        if var purchasing = out["purchasingInformation"] as? [String: Any] {
            purchasing["id"] = isUpdate ? (context.destPreStageIds["purchasingInformation"] ?? "-1") : "-1"
            purchasing["versionLock"] = isUpdate ? (context.destVersionLocks["purchasingInformation"] ?? 0) : 0
            out["purchasingInformation"] = purchasing
        }
        if var accounts = out["accountSettings"] as? [String: Any] {
            accounts["id"] = isUpdate ? (context.destPreStageIds["accountSettings"] ?? "-1") : "-1"
            accounts["versionLock"] = isUpdate ? (context.destVersionLocks["accountSettings"] ?? 0) : 0
            // the local admin account's password is never returned, and the
            // API doesn't say whether an update without it keeps it: taken
            // from Settings › Secrets, or the update is Blocked
            accounts["adminPassword"] = nil
            let hasLocalAdmin = accounts["localAdminAccountEnabled"] as? Bool == true
            // no local admin account, no password: nothing to say
            if hasLocalAdmin {
                if let secret = context.secrets["prestageadmin"] {
                    accounts["adminPassword"] = secret
                    // one password for all of them, whatever the source has
                    warnings.append(isUpdate
                        ? "The local admin account gets the PreStage admin password from Settings › Secrets, also when the destination has another one. Every PreStage with a local admin account that is created or updated gets the same password."
                        : "The local admin account gets the PreStage admin password from Settings › Secrets. Every PreStage with a local admin account that is created or updated gets the same password.")
                } else {
                    if isUpdate {
                        updateBlockReasons.append("Set the PreStage admin password in Settings › Secrets.")
                    }
                    warnings.append("The admin password isn’t returned by the API; set it on the destination PreStage.")
                }
            }
            out["accountSettings"] = accounts
        }
        out["versionLock"] = isUpdate ? context.destVersionLocks["root"] : nil

        // enrollment customization, profiles and packages by name through the id maps
        let customizationId = "\(out["enrollmentCustomizationId"] ?? "")"
        if !customizationId.isEmpty && customizationId != "0" {
            if let name = context.sourceName("enrollmentcustomizations", id: customizationId),
               let destId = context.destId("enrollmentcustomizations", named: name) {
                out["enrollmentCustomizationId"] = destId
            } else {
                out["enrollmentCustomizationId"] = "0"
                warnings.append("The enrollment customization doesn’t exist on the destination and is cleared.")
            }
        }

        let profileType = type.key == "computerprestages" ? "osxconfigurationprofiles" : "mobiledeviceconfigurationprofiles"
        remapIdArray(&out, key: "prestageInstalledProfileIds", lookupType: profileType,
                     label: "configuration profile", context: context, warnings: &warnings)
        // only a computer PreStage has packages (the mobile schema has none)
        if type.key == "computerprestages" {
            remapIdArray(&out, key: "customPackageIds", lookupType: "packages",
                         label: "package", context: context, warnings: &warnings)
        }
        let profileLabels = ["pssoConfigProfileId": "Platform SSO configuration profile",
                             "rtsConfigProfileId": "return-to-service configuration profile"]
        for key in ["pssoConfigProfileId", "rtsConfigProfileId"] {
            let value = "\(out[key] ?? "")"
            guard !value.isEmpty, value != "0", value != "<null>" else { continue }
            if let name = context.sourceName(profileType, id: value),
               let destId = context.destId(profileType, named: name) {
                out[key] = destId
            } else {
                out[key] = nil
                warnings.append("The \(profileLabels[key] ?? key) doesn’t exist on the destination and is cleared.")
            }
        }

        let dpId = "\(out["customPackageDistributionPointId"] ?? "")"
        if !dpId.isEmpty && dpId != "0" && dpId != "<null>" {
            if let mapped = context.mappings.distributionPoints[dpId] {
                out["customPackageDistributionPointId"] = mapped
            } else {
                warnings.append("The custom package distribution point isn’t mapped; map it in the Clone Tenant wizard.")
            }
        }

        // a manual Recovery Lock password is never returned by the API but is
        // required when enabled (omitting it is a 400): take it from Settings ›
        // Secrets; without one a create writes a placeholder, and an update is
        // Blocked, as it would replace the password set on the destination
        // (decided by Jordy on 2026-12-17)
        if out["enableRecoveryLock"] as? Bool == true,
           "\(out["recoveryLockPasswordType"] ?? "")" == "MANUAL" {
            if let secret = context.secrets["recoverylock"] {
                out["recoveryLockPassword"] = secret
            } else if isUpdate {
                out["recoveryLockPassword"] = nil
                updateBlockReasons.append("Set the Recovery Lock password in Settings › Secrets.")
            } else {
                out["recoveryLockPassword"] = placeholderSecret
                warnings.append("The Recovery Lock password isn’t returned by the API; a placeholder is written. Change it on the destination.")
            }
        }

        if out["defaultPrestage"] as? Bool == true {
            warnings.append("This is the default PreStage; migrate it last if other PreStages change the default.")
        }

        do {
            let body = try JSONSerialization.data(withJSONObject: out, options: [.sortedKeys])
            return .write(TransformedObject(body: body, contentType: "application/json", warnings: warnings,
                                            updateBlockReason: updateBlockReasons.isEmpty ? nil : updateBlockReasons.joined(separator: " ")))
        } catch {
            return .blocked(reason: "The payload couldn’t be encoded: \(error.localizedDescription)")
        }
    }

    /// A mobile device PreStage's names block. Jamf Pro answers 500 without
    /// the block, and for a name without `id` and `used` (WATCHLIST.md), so
    /// there is always a block and every name gets both: the destination's own
    /// values for a name it already has, "-1" and false for any other. The
    /// source's values are never sent, and a comparison leaves both out. It
    /// leaves out the order too: Jamf returns the names by their `id`,
    /// whatever order they were sent in.
    private static func preStageNames(_ source: [String: Any]?, context: TransformContext) -> [String: Any] {
        var names = source ?? ["assignNamesUsing": "Default Names", "deviceNamePrefix": "", "deviceNameSuffix": "",
                               "singleDeviceName": "", "manageNames": false, "deviceNamingConfigured": false]
        // a name can be in the list twice: each entry on the destination is used once
        var available = context.destPreStageNames
        var list = names["prestageDeviceNames"] as? [[String: Any]] ?? []
        if context.isForComparison {
            list.sort { ($0["deviceName"] as? String ?? "") < ($1["deviceName"] as? String ?? "") }
        }
        names["prestageDeviceNames"] = list.map { entry -> [String: Any] in
            var entry = entry
            entry["id"] = nil
            entry["used"] = nil
            if context.isForComparison { return entry }
            if case .update = context.action,
               let index = available.firstIndex(where: { $0.name == entry["deviceName"] as? String }) {
                let own = available.remove(at: index)
                entry["id"] = own.id
                entry["used"] = own.used
            } else {
                entry["id"] = "-1"
                entry["used"] = false
            }
            return entry
        }
        return names
    }

    /// The device names a mobile device PreStage has, with their own `id` and `used`.
    static func deviceNames(in json: [String: Any]) -> [PreStageDeviceName] {
        ((json["names"] as? [String: Any])?["prestageDeviceNames"] as? [[String: Any]] ?? []).compactMap { entry in
            guard let name = entry["deviceName"] as? String, let id = entry["id"], !(id is NSNull) else { return nil }
            return PreStageDeviceName(name: name, id: "\(id)", used: entry["used"] as? Bool ?? false)
        }
    }

    // MARK: Blueprints

    private static func transformBlueprint(source: [String: Any],
                                           context: TransformContext, warnings: inout [String]) -> TransformOutcome {
        var out = source
        // a division belongs to the source's Jamf Account (a PATCH with one
        // answers 409 DIVISION_PATCH_NOT_ALLOWED)
        if let division = out["divisionId"], !(division is NSNull), !"\(division)".isEmpty {
            warnings.append("The Blueprint’s division belongs to the source; it is copied without one. Assign a division on the destination if needed.")
        }
        for readOnly in ["id", "created", "updated", "deploymentState", "divisionId"] {
            out[readOnly] = nil
        }

        // device groups are referenced by groupPlatformId UUID
        if var scope = out["scope"] as? [String: Any], let groups = scope["deviceGroups"] as? [String] {
            var remapped = [String]()
            for uuid in groups {
                if let name = context.sourceName(platformGroupsKey, id: uuid),
                   let destUuid = context.destId(platformGroupsKey, named: name) {
                    remapped.append(destUuid)
                } else {
                    return .blocked(reason: "A scoped device group doesn’t exist on the destination, or more than one device group of its kind has its name there.")
                }
            }
            scope["deviceGroups"] = remapped
            out["scope"] = scope
        }
        if var predicate = out["activationPredicate"] as? String, !predicate.isEmpty {
            for (uuid, name) in context.sourceNamesById[platformGroupsKey] ?? [:] where predicate.contains(uuid) {
                guard let destUuid = context.destId(platformGroupsKey, named: name) else {
                    return .blocked(reason: "The activation predicate references a device group that doesn’t exist on the destination, or more than one device group of its kind has its name there.")
                }
                predicate = predicate.replacingOccurrences(of: uuid, with: destUuid)
            }
            out["activationPredicate"] = predicate
        }

        // configuration-profile components get fresh payload identifiers;
        // app-managed components reference the source tenant's VPP assets
        out = reassignPayloadIdentifiers(in: out, forComparison: context.isForComparison) { note in
            if note == "app-managed" {
                warnings.append("An app-managed component references VPP assets that belong to the source tenant; check it on the destination.")
            }
        } as? [String: Any] ?? out

        do {
            let body = try JSONSerialization.data(withJSONObject: out, options: [.sortedKeys])
            return .write(TransformedObject(body: body, contentType: "application/json", warnings: warnings))
        } catch {
            return .blocked(reason: "The payload couldn’t be encoded: \(error.localizedDescription)")
        }
    }

    private static func reassignPayloadIdentifiers(in value: Any, forComparison: Bool, note: (String) -> Void) -> Any {
        if var dict = value as? [String: Any] {
            if dict["payloadIdentifier"] is String {
                // every write needs fresh identifiers; a diff needs stable
                // ones, or identical blueprints would never compare equal
                dict["payloadIdentifier"] = forComparison ? "(payload-identifier)" : UUID().uuidString
            }
            if let type = dict["type"] as? String, type.contains("app-managed") {
                note("app-managed")
            }
            for (key, nested) in dict {
                dict[key] = reassignPayloadIdentifiers(in: nested, forComparison: forComparison, note: note)
            }
            return dict
        }
        if let array = value as? [Any] {
            return array.map { reassignPayloadIdentifiers(in: $0, forComparison: forComparison, note: note) }
        }
        return value
    }

    // MARK: Compliance Benchmarks

    private static func transformBenchmark(source: [String: Any],
                                           context: TransformContext, warnings: inout [String]) -> TransformOutcome {
        // the POST shape differs from the GET shape: only known fields go out,
        // and the source's baselineId becomes sourceBaselineId
        var out = [String: Any]()
        out["title"] = source["title"]
        if let description = source["description"] { out["description"] = description }
        if let enforcementMode = source["enforcementMode"] { out["enforcementMode"] = enforcementMode }
        if let versions = source["selectedOsVersions"] { out["selectedOsVersions"] = versions }
        out["sourceBaselineId"] = source["baselineId"] ?? source["sourceBaselineId"]
        if let rules = source["rules"] as? [[String: Any]] {
            out["rules"] = rules.map { rule -> [String: Any] in
                var trimmed = [String: Any]()
                trimmed["id"] = rule["id"]
                if let enabled = rule["enabled"] { trimmed["enabled"] = enabled }
                if let odv = rule["odv"] { trimmed["odv"] = odv }
                return trimmed
            }
        }
        if var target = source["target"] as? [String: Any], let groups = target["deviceGroups"] as? [String] {
            var remapped = [String]()
            for uuid in groups {
                if let name = context.sourceName(platformGroupsKey, id: uuid),
                   let destUuid = context.destId(platformGroupsKey, named: name) {
                    remapped.append(destUuid)
                } else {
                    return .blocked(reason: "A targeted device group doesn’t exist on the destination, or more than one device group of its kind has its name there.")
                }
            }
            target["deviceGroups"] = remapped
            out["target"] = target
        }

        do {
            let body = try JSONSerialization.data(withJSONObject: out, options: [.sortedKeys])
            return .write(TransformedObject(body: body, contentType: "application/json", warnings: warnings))
        } catch {
            return .blocked(reason: "The payload couldn’t be encoded: \(error.localizedDescription)")
        }
    }

    /// Remaps an id field via the source name and destination id lookups.
    private static func remapNamedId(_ json: inout [String: Any], idKey: String, lookupType: String,
                                     label: String, context: TransformContext, warnings: inout [String]) {
        let value = "\(json[idKey] ?? "")"
        guard !value.isEmpty, value != "-1", value != "0", value != "<null>" else { return }
        if let name = context.sourceName(lookupType, id: value),
           let destId = context.destId(lookupType, named: name) {
            json[idKey] = destId
        } else {
            json[idKey] = "-1"
            warnings.append("The \(label) doesn’t exist on the destination and is cleared.")
        }
    }

    /// Remaps an array of ids, dropping entries that don't exist on the destination.
    private static func remapIdArray(_ json: inout [String: Any], key: String, lookupType: String,
                                     label: String, context: TransformContext, warnings: inout [String]) {
        guard let ids = json[key] as? [Any] else { return }
        var remapped = [String]()
        for id in ids {
            let value = "\(id)"
            if let name = context.sourceName(lookupType, id: value),
               let destId = context.destId(lookupType, named: name) {
                remapped.append(destId)
            } else {
                warnings.append("A \(label) referenced by the PreStage doesn’t exist on the destination and is left out.")
            }
        }
        json[key] = remapped
    }

    /// Remaps categoryId/categoryName to the destination's category.
    private static func remapCategory(_ json: inout [String: Any], context: TransformContext, warnings: inout [String]) {
        var name = json["categoryName"] as? String
        if name == nil || name?.isEmpty == true {
            let sourceId = "\(json["categoryId"] ?? "")"
            if !sourceId.isEmpty && sourceId != "-1" && sourceId != "<null>" {
                name = context.sourceName("categories", id: sourceId)
                if name == nil {
                    warnings.append("The category couldn’t be found on the source; the object is written without one.")
                }
            }
        }
        guard let name, !name.isEmpty, name != "NONE", name != "No category assigned" else {
            json["categoryId"] = "-1"
            json["categoryName"] = nil
            return
        }
        if let destId = context.destId("categories", named: name) {
            json["categoryId"] = destId
            if json["categoryName"] != nil { json["categoryName"] = name }
        } else {
            warnings.append("Category “\(name)” doesn’t exist on the destination; the object is written without one.")
            json["categoryId"] = "-1"
            json["categoryName"] = nil
        }
    }

    /// Remaps siteId to the destination's site (source id → name → destination id).
    private static func remapSite(_ json: inout [String: Any], context: TransformContext, warnings: inout [String]) {
        let sourceSiteId = "\(json["siteId"] ?? "")"
        guard !sourceSiteId.isEmpty, sourceSiteId != "-1", sourceSiteId != "<null>" else {
            json["siteId"] = "-1"
            return
        }
        if let siteName = context.sourceName("sites", id: sourceSiteId),
           let destSiteId = context.destId("sites", named: siteName) {
            json["siteId"] = destSiteId
        } else {
            warnings.append("The site doesn’t exist on the destination; the object is written without one.")
            json["siteId"] = "-1"
        }
    }
}
