//
//  ClassicTransformer.swift
//  JamfMigrator
//
//  Per-type rewriting of Classic XML payloads before they are written to the
//  destination.
//

import Foundation

enum ClassicTransformer {

    /// The warning on a policy or macOS profile with Self Service
    /// notifications turned on, copied to a destination that drops them.
    static let selfServiceNotificationsWarning =
        "This Jamf Pro version doesn’t keep Self Service notification settings; set them in Jamf Pro after copying."

    /// Whether a destination of this Jamf Pro version drops the Self
    /// Service notification settings of a policy or macOS profile on save:
    /// 11.34.x and 11.35.x (seen on the 11.34.0 beta and release and the
    /// 11.35.0 beta; see WATCHLIST.md).
    static func dropsSelfServiceNotifications(_ version: String?) -> Bool {
        guard let version else { return false }
        return version.hasPrefix("11.34.") || version.hasPrefix("11.35.")
    }

    /// The Self Service notification fields of a policy or macOS profile.
    static let selfServiceNotificationFields = ["notification", "notification_type", "notification_subject", "notification_message"]

    /// A policy or macOS profile as Preview, Run and Verify compare it: with
    /// notifications off, its notification fields are Jamf's defaults and
    /// count as absent, as Jamf Pro 11.34 and 11.35 drop or omit them
    /// (decided by Jordy on 2026-11-16). Each side is judged on its own, so a
    /// side with notifications on keeps them and a real difference shows.
    static func comparingSelfServiceNotifications(_ dictionary: [String: Any], typeKey: String) -> [String: Any] {
        guard let root = ["policies": "policy", "osxconfigurationprofiles": "os_x_configuration_profile"][typeKey],
              var object = dictionary[root] as? [String: Any],
              var selfService = object["self_service"] as? [String: Any],
              !notificationsTurnedOn(selfService) else { return dictionary }
        for field in selfServiceNotificationFields { selfService[field] = nil }
        // a section left empty compares as an empty or missing one
        object["self_service"] = selfService.isEmpty ? "" : selfService
        var result = dictionary
        result[root] = object
        return result
    }

    /// `hasSelfServiceNotifications` for a parsed Self Service section.
    private static func notificationsTurnedOn(_ selfService: [String: Any]) -> Bool {
        let notification = selfService["notification"]
        let values = notification as? [Any] ?? [notification as Any]
        let turnedOn = values.contains { ($0 as? String)?.lowercased() == "true" }
        let worded = ["notification_subject", "notification_message"].contains {
            !(selfService[$0] as? String ?? "").isEmpty
        }
        return turnedOn || worded
    }

    /// Whether the Self Service section has notifications turned on: a
    /// `notification` that is true, or a notification subject or message.
    /// Jamf's defaults (notification false, type "Self Service", nothing
    /// else) are off: a destination dropping them loses nothing
    /// (decided by Jordy on 2026-11-02). A profile repeats `notification`
    /// (on/off, then the type), so every one is read.
    static func hasSelfServiceNotifications(_ xml: String) -> Bool {
        let selfService = ClassicXML.value(of: "self_service", in: xml)
        let turnedOn = ClassicXML.values(of: "notification", in: selfService).contains {
            ClassicXML.unescape($0).trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "true"
        }
        let worded = ["notification_subject", "notification_message"].contains {
            !ClassicXML.text(of: $0, in: selfService).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return turnedOn || worded
    }

    /// The warning on a policy with Maintenance › Fix Disk Permissions
    /// turned on, copied to a destination that doesn't keep it.
    static let fixDiskPermissionsWarning =
        "This Jamf Pro version doesn’t keep Fix Disk Permissions; the policy is copied with it turned off."

    /// Whether a destination of this Jamf Pro version stores a policy's Fix
    /// Disk Permissions as off: 11.34 and later accept it turned on but keep
    /// it off, and no longer show it (confirmed by Jamf on 2026-11-14; see
    /// WATCHLIST.md).
    static func dropsFixDiskPermissions(_ version: String?) -> Bool {
        guard let version else { return false }
        let parts = version.prefix { $0.isNumber || $0 == "." }.split(separator: ".").compactMap { Int($0) }
        guard parts.count >= 2 else { return false }
        return parts[0] > 11 || (parts[0] == 11 && parts[1] >= 34)
    }

    /// A policy as Preview, Run and Verify compare it: with Fix Disk
    /// Permissions off, the field counts as absent, as Jamf Pro 11.34 and
    /// later may leave it out (decided by Jordy on 2026-11-23, like the Self
    /// Service notifications). Each side is judged on its own, so a side with
    /// it on keeps it and a real difference shows.
    static func comparingFixDiskPermissions(_ dictionary: [String: Any], typeKey: String) -> [String: Any] {
        guard typeKey == "policies",
              var object = dictionary["policy"] as? [String: Any],
              var maintenance = object["maintenance"] as? [String: Any],
              !isOn(maintenance["permissions"] as? String ?? "") else { return dictionary }
        maintenance["permissions"] = nil
        // a section left empty compares as an empty or missing one
        object["maintenance"] = maintenance.isEmpty ? "" : maintenance
        var result = dictionary
        result["policy"] = object
        return result
    }

    /// Whether the policy has Maintenance › Fix Disk Permissions turned on.
    static func hasFixDiskPermissions(_ xml: String) -> Bool {
        isOn(ClassicXML.text(of: "permissions", in: ClassicXML.value(of: "maintenance", in: xml)))
    }

    /// A Classic flag that is on: true or 1, as `PayloadDiff` treats them alike.
    private static func isOn(_ value: String) -> Bool {
        ["true", "1"].contains(value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    /// An object as Preview, Run and Verify compare it: every field that
    /// counts as absent when it's off on that side (the Self Service
    /// notifications, Fix Disk Permissions). Used for the source and the
    /// destination alike, so both sides are always normalized the same way.
    static func comparing(_ dictionary: [String: Any], typeKey: String) -> [String: Any] {
        comparingFixDiskPermissions(comparingSelfServiceNotifications(dictionary, typeKey: typeKey), typeKey: typeKey)
    }

    /// Rewrites a source object's Classic XML for the destination.
    static let diskEncryptionConfigurationReason = "This policy applies a disk encryption configuration, which isn’t migrated; set it in the policy on the destination."

    /// Whether a policy's disk encryption block names a configuration
    /// (`disk_encryption_configuration_id` or
    /// `remediate_disk_encryption_configuration_id` above 0).
    static func usesDiskEncryptionConfiguration(_ xml: String) -> Bool {
        let block = ClassicXML.value(of: "disk_encryption", in: xml)
        return ["disk_encryption_configuration_id", "remediate_disk_encryption_configuration_id"].contains { tag in
            (Int(ClassicXML.text(of: tag, in: block).trimmingCharacters(in: .whitespaces)) ?? 0) > 0
        }
    }

    static func transform(type: ObjectType, xml: String, context: TransformContext) -> TransformOutcome {
        var out = xml
        var warnings = [String]()
        var icon: SelfServiceIcon? = nil
        var createPathOverride: String? = nil
        var updateBlockReason: String? = nil
        let isUpdate: Bool
        if case .update = context.action { isUpdate = true } else { isUpdate = false }

        // every nested <id> is stripped; Classic resolves references by name
        out = ClassicXML.strippingTag("id", from: out)

        switch type.key {
        case "sites", "softwareupdateservers", "printers", "dockitems", "userextensionattributes":
            break

        case "webhooks":
            if out.contains("password_sha256") {
                out = ClassicXML.replacing(pattern: "<password_sha256[^>]*>(.*?)</password_sha256>", in: out, with: "")
                warnings.append("The webhook password isn’t returned by the API; set it on the destination.")
            }

        case "networksegments":
            // netboot/distribution servers and JCDS URLs don't transfer
            out = ClassicXML.replacing(pattern: "<distribution_server>(.*?)</distribution_server>", in: out, with: "<distribution_server/>")
            if ClassicXML.value(of: "distribution_point", in: out) == "Cloud Distribution Point" {
                out = ClassicXML.replacing(pattern: "<url>(.*?)</url>", in: out, with: "<url/>")
            }
            if !context.includedTypes.contains("softwareupdateservers") {
                out = ClassicXML.replacing(pattern: "<swu_server>(.*?)</swu_server>", in: out, with: "<swu_server/>")
            }

        case "ldapservers", "directorybindings":
            // the API only returns a hash: write the secret from Settings; a
            // create without one gets a placeholder, an update never does
            // (decided by Jordy on 2026-12-17: it would replace the password
            // set on the destination), so it waits for Settings › Secrets
            let secret = context.secrets[type.key == "ldapservers" ? "ldap" : "bind"]
            if out.contains("password_sha256") {
                if let secret {
                    out = ClassicXML.replacing(pattern: "<password_sha256[^>]*>(.*?)</password_sha256>", in: out,
                                               with: "<password>\(ClassicXML.escape(secret))</password>")
                } else if isUpdate {
                    out = ClassicXML.replacing(pattern: "<password_sha256[^>]*>(.*?)</password_sha256>", in: out, with: "")
                    updateBlockReason = type.key == "ldapservers"
                        ? "Set the LDAP bind password in Settings › Secrets."
                        : "Set the directory binding password in Settings › Secrets."
                } else {
                    out = ClassicXML.replacing(pattern: "<password_sha256[^>]*>(.*?)</password_sha256>", in: out,
                                               with: "<password>\(placeholderSecret)</password>")
                    warnings.append("The \(type.key == "ldapservers" ? "LDAP" : "bind") password isn’t returned by the API; a placeholder is written. Change it on the destination.")
                }
            }

        case "users":
            out = ClassicXML.replacing(pattern: "<self_service_icon>.*?</self_service_icon>", in: out, with: "<self_service_icon/>")
            for tag in ["enable_custom_photo_url", "custom_photo_url", "links", "ldap_server"] {
                out = ClassicXML.strippingTag(tag, from: out)
            }

        case "usergroups":
            // member detail fields conflict on the destination
            for tag in ["full_name", "phone_number", "email_address"] {
                out = ClassicXML.strippingTag(tag, from: out)
            }

        case "jamfgroups":
            // passwords never transfer; group payloads have none, but strip defensively
            out = ClassicXML.replacing(pattern: "<password_sha256[^>]*>(.*?)</password_sha256>", in: out, with: "")
            // LDAP reference needs the destination server's id
            let ldapName = ClassicXML.text(of: "name", in: ClassicXML.value(of: "ldap_server", in: out))
            if !ldapName.isEmpty {
                if let destLdapId = context.destId("ldapservers", named: ldapName) {
                    out = ClassicXML.replacing(pattern: "<ldap_server>.*?</ldap_server>", in: out,
                                               with: "<ldap_server><id>\(destLdapId)</id></ldap_server>")
                } else {
                    return .blocked(reason: "LDAP server “\(ldapName)” doesn’t exist on the destination.")
                }
            }

        case "advancedcomputersearches":
            out = ClassicXML.strippingTag("computers", from: out)

        case "advancedusersearches":
            out = ClassicXML.strippingTag("users", from: out)

        case "classes":
            if ClassicXML.value(of: "source", in: out) == "Apple School Manager" {
                return .blocked(reason: "Apple School Manager classes aren’t migrated.")
            }
            for tag in ["student_ids", "teacher_ids", "student_group_ids", "teacher_group_ids", "mobile_device_group_ids"] {
                out = ClassicXML.strippingTag(tag, from: out)
            }

        case "osxconfigurationprofiles", "mobiledeviceconfigurationprofiles":
            if type.key == "osxconfigurationprofiles",
               ClassicXML.value(of: "payloads", in: out).range(of: "com.apple.security.FDERecoveryKeyEscrow", options: .caseInsensitive) != nil {
                return .blocked(reason: "FileVault payloads aren’t migrated and must be recreated manually.")
            }
            // Jamf Pro 11.34 and 11.35 drop these on save (decided by Jordy on
            // 2026-11-02: say so on the row and in the run report when they're on)
            if type.key == "osxconfigurationprofiles", Self.dropsSelfServiceNotifications(context.destinationVersion),
               Self.hasSelfServiceNotifications(xml) {
                warnings.append(Self.selfServiceNotificationsWarning)
            }
            // double-encoded & in profile names breaks the payload
            out = out.replacingOccurrences(of: "&amp;amp;", with: "%26;")
            // limitations/exclusions LDAP references don't resolve
            out = ClassicXML.strippingTag("limit_to_users", from: out)
            // keep the destination profile's UUID on update so devices update in place
            if case .update = context.action, let destUUID = context.destProfileUUID, !destUUID.isEmpty {
                let sourceUUID = ClassicXML.value(of: "uuid", in: ClassicXML.value(of: "general", in: xml))
                if !sourceUUID.isEmpty {
                    out = out.replacingOccurrences(of: sourceUUID, with: destUUID)
                }
            }

        case "ebooks", "restrictedsoftware":
            break

        case "licensedsoftware":
            // the matching computers come from inventory, and license
            // attachments are files the XML can't carry
            out = ClassicXML.strippingTag("computers", from: out)
            if ClassicXML.value(of: "attachments", in: out).contains("<") {
                warnings.append("License attachments aren’t copied; add them on the destination.")
            }
            out = ClassicXML.strippingTag("attachments", from: out)

        case "policies", "macapplications", "mobiledeviceapplications":
            // a disk encryption configuration is referenced by the source's id,
            // and the configurations aren't migrated: never point at another one
            if type.key == "policies", Self.usesDiskEncryptionConfiguration(xml) {
                return .blocked(reason: Self.diskEncryptionConfigurationReason)
            }
            // Jamf Pro 11.34 and 11.35 drop a policy's Self Service notification
            // settings on save, as a profile's (decided by Jordy on 2026-11-02)
            if type.key == "policies", Self.dropsSelfServiceNotifications(context.destinationVersion),
               Self.hasSelfServiceNotifications(xml) {
                warnings.append(Self.selfServiceNotificationsWarning)
            }
            // Jamf Pro 11.34 and later keep Fix Disk Permissions off (decided
            // by Jordy on 2026-11-23: say so when the source has it on)
            if type.key == "policies", Self.dropsFixDiskPermissions(context.destinationVersion),
               Self.hasFixDiskPermissions(xml) {
                warnings.append(Self.fixDiskPermissionsWarning)
            }
            // self-service icon: captured here, copied by the engine after the write
            if out.contains("</self_service_icon>") {
                let iconXml = ClassicXML.value(of: "self_service_icon", in: xml)
                let iconName = ClassicXML.text(of: "filename", in: iconXml)
                var iconUri = ClassicXML.text(of: "uri", in: iconXml)
                if type.key != "policies", let index = iconUri.firstIndex(of: "&") {
                    iconUri = String(iconUri.prefix(upTo: index))
                }
                let iconId = Self.iconId(fromUri: iconUri)
                if !iconId.isEmpty && iconId != "0" {
                    let displayName = ClassicXML.text(of: "self_service_display_name",
                                                      in: ClassicXML.value(of: "self_service", in: xml))
                    icon = SelfServiceIcon(name: iconName, sourceId: iconId, uri: iconUri,
                                           displayName: displayName)
                }
            }
            if type.key != "policies" {
                // app icons live in general/icon; a foreign CDN URI is ignored
                // on write, so capture it for the engine and strip the block
                if icon == nil, out.contains("</icon>") {
                    let iconXml = ClassicXML.value(of: "icon", in: ClassicXML.value(of: "general", in: xml))
                    let iconName = ClassicXML.text(of: "name", in: iconXml)
                    var iconUri = ClassicXML.text(of: "uri", in: iconXml)
                    if let index = iconUri.firstIndex(of: "&") {
                        iconUri = String(iconUri.prefix(upTo: index))
                    }
                    let iconId = Self.iconId(fromUri: iconUri)
                    if !iconId.isEmpty && iconId != "0" {
                        icon = SelfServiceIcon(name: iconName, sourceId: iconId, uri: iconUri)
                    }
                }
                out = ClassicXML.strippingTag("icon", from: out)
                // the server derives internal_app itself; it never round-trips
                out = ClassicXML.strippingTag("internal_app", from: out)
                // VPP licenses belong to each tenant's own token
                if out.contains("<vpp>") {
                    out = ClassicXML.replacing(pattern: "<vpp>(.*?)</vpp>", in: out,
                                               with: "<vpp><assign_vpp_device_based_licenses>false</assign_vpp_device_based_licenses><vpp_admin_account_id>-1</vpp_admin_account_id></vpp>")
                    warnings.append("VPP assignment is reset; licenses belong to the destination tenant’s own token.")
                }
            }
            // names that start with a space lose it on create
            out = ClassicXML.replacing(pattern: "<name> ", in: out, with: "<name>&#xA0;")
            for tag in ["limit_to_users", "open_firmware_efi_password", "self_service_icon"] {
                out = ClassicXML.strippingTag(tag, from: out)
            }
            // the accounts payload only returns a hash; Settings › Secrets has
            // no value for it, so a create gets a placeholder and an update
            // is never written over the destination's password (decided by
            // Jordy on 2026-12-17)
            if out.contains("password_sha256") {
                if isUpdate {
                    out = ClassicXML.replacing(pattern: "<password_sha256[^>]*>(.*?)</password_sha256>", in: out, with: "")
                    updateBlockReason = "This policy sets a local account password, which Jamf Pro doesn’t return; updating it would replace that password, so change the policy in Jamf Pro."
                } else {
                    out = ClassicXML.replacing(pattern: "<password_sha256[^>]*>(.*?)</password_sha256>", in: out,
                                               with: "<password>\(placeholderSecret)</password>")
                    warnings.append("A managed-account password is replaced with a placeholder; set the real one on the destination.")
                }
            }
            out = ClassicXML.replacing(pattern: "<management_password_sha256[^>]*>(.*?)</management_password_sha256>", in: out, with: "")

        case "patchpolicies":
            // created under the destination's patch title
            let sourceTitleId = ClassicXML.value(of: "software_title_configuration_id", in: xml)
            guard let sourceTitleName = context.sourceName("patchsoftwaretitles", id: sourceTitleId),
                  let destTitleId = context.destId("patchsoftwaretitles", named: sourceTitleName) else {
                return .blocked(reason: "The patch title for this policy doesn’t exist on the destination.")
            }
            out = ClassicXML.strippingTag("software_title_configuration_id", from: out)
            createPathOverride = "proclassic/patchpolicies/softwaretitleconfig/id/\(destTitleId)"

        default:
            return .blocked(reason: "\(type.displayName) aren’t supported by this version of the app.")
        }

        guard let body = out.data(using: .utf8) else {
            return .blocked(reason: "The payload isn’t valid UTF-8.")
        }
        return .write(TransformedObject(body: body,
                                        contentType: "application/xml",
                                        createPathOverride: createPathOverride,
                                        warnings: warnings,
                                        icon: icon,
                                        updateBlockReason: updateBlockReason))
    }

    /// The icon id from a self-service icon URI (…?id=123 or …/123).
    static func iconId(fromUri uri: String) -> String {
        guard !uri.isEmpty else { return "0" }
        if let index = uri.firstIndex(of: "=") {
            let after = uri.suffix(from: index).dropFirst()
            if let amp = after.firstIndex(of: "&") {
                return String(after.prefix(upTo: amp))
            }
            return String(after)
        }
        return uri.split(separator: "/").last.map(String.init) ?? "0"
    }
}
