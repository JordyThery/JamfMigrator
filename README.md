<p align="center">
  <img src="docs/icon.png" width="128" alt="Jamf Migrator app icon">
</p>

# Jamf Migrator

*Copy a Jamf tenant to another, or any selection down to one object.*

[![Latest release](https://img.shields.io/github/v/release/JordyThery/JamfMigrator?label=release)](https://github.com/JordyThery/JamfMigrator/releases/latest)
![macOS 26+](https://img.shields.io/badge/macOS-26%2B-blue)
[![License: MIT](https://img.shields.io/badge/license-MIT-green)](LICENSE)

A macOS app that copies a source Jamf tenant to a destination tenant — or any
selection down to a single object — with a read-only Preview, a resumable run,
and a gated wipe.

![Preview in Demo Mode: object types in the sidebar, the categories to create, update or leave unchanged with their checkboxes, and the source-to-destination differences of the selected category](docs/screenshot-preview.png)

Jamf Migrator started as a fork of [Replicator](https://github.com/jamf/Replicator)
by Jamf Professional Services (MIT license) and has been rewritten as a SwiftUI
app for macOS 26 on top of the Jamf Platform API and the Jamf Pro APIs.

## Requirements

- macOS 26 or later
- Per tenant: a Jamf Platform API integration from Jamf Account, or a Jamf Pro
  API client or user account, with the permissions in
  [Permissions](#permissions)

## Install

Download `JamfMigrator-<version>.zip` from
[Releases](https://github.com/JordyThery/JamfMigrator/releases/latest), unzip
it, and move Jamf Migrator to Applications. It’s signed with Developer ID and
notarized.

## Connections

Each tenant is added in **Settings › Connections** with one of two connection
kinds:

- **Jamf Platform API** (default): the region, the tenant’s Environment ID,
  and an API integration’s client ID and secret from
  [Jamf Account](https://account.jamf.com).
- **Jamf Pro** (a direct connection, for tenants without Jamf Platform API
  access): the server URL (`https://yourcompany.jamfcloud.com`) with either an
  **API client** or a **Jamf Pro username and password**. A username and
  password sign in for a token; requests never use Basic authentication.

The two kinds mix freely: a Jamf Platform API source can copy to a direct
destination and the reverse. **Blueprints and Compliance Benchmarks exist only
behind the Jamf Platform API gateway**; while a selected tenant connects
directly to Jamf Pro, those types are grayed out and left out of Preview.

Client secrets and passwords are stored in the macOS Keychain (service
`JamfMigrator-tenant`), never on disk.

## What gets copied

Objects migrate in dependency order and are matched **by name** on the
destination. **Preview** (the dry run) reads both tenants, writes nothing, and
labels every object:

| Outcome | Meaning |
|---|---|
| **Create** | Not on the destination yet. |
| **Update** | Exists but differs; the inspector shows a field-level diff. |
| **Replace** | Compliance Benchmarks only: deleted and recreated (they have no update endpoint). |
| **Unchanged** | Identical; skipped. |
| **Blocked** | Can’t be migrated; the reason is shown. |

| Step | Object types |
|---|---|
| 1 | Sites |
| 2 | Categories, buildings, departments, network segments |
| 3 | Computer, mobile device and user extension attributes |
| 4 | Scripts, packages (records only), distribution points |
| 5 | Jamf Pro user and group accounts, LDAP servers, users, user groups, directory bindings, software update servers |
| 6 | Smart and static computer and mobile device groups, advanced searches |
| 7 | Configuration profiles, Mac and mobile device apps (with their Self Service icons), eBooks, classes, restricted and licensed software, printers, Dock items |
| 8 | Policies (with their Self Service icons), patch management titles and policies, App Installers |
| 9 | Enrollment customizations (without their panes and branding image: add those on the destination) |
| 10 | Computer and mobile device PreStages (with ADE and distribution point mapping) |
| 11 | Blueprints *(Jamf Platform API only)*: deployed on the destination only when deployed on the source; an out-of-date one is deployed with a warning |
| 12 | Compliance Benchmarks *(Jamf Platform API only)* |
| 13 | Webhooks and tenant settings: check-in, inventory collection, SMTP, Self Service, re-enrollment, LAPS, onboarding, single sign-on |

Onboarding items are matched by name on the destination; single sign-on that
is off on the destination stays off.

### What can’t be copied (the manual checklist)

Before every clone, the Clone Tenant wizard lists the tokens, certificates,
API roles and clients, and package files below.

- **ADE tokens**: create one per tenant in Apple Business or Apple School
  Manager with the destination’s public key. The wizard maps the instances.
- **Apps and Books (VPP) tokens**, the **APNs certificate**, **SSO
  certificates**, and **API roles and clients**.
- **Package files**: the records are copied; the files must already be on the
  destination’s distribution points.
- **License attachments** on licensed software: the licenses are copied, the
  attached files aren’t (the run report warns).
- **Secrets the API won’t return**: the directory binding, LDAP, file share
  (read/write and read-only), PreStage admin and PreStage Recovery Lock
  passwords are taken from **Settings › Secrets**. Without one, a new LDAP
  server, directory binding or manual Recovery Lock gets a placeholder
  password, and a new file share or PreStage admin account is created without
  its password; the row warns, and you set the real one on the destination. An
  Update that needs a missing password is Blocked until it is in Settings ›
  Secrets. The PreStage admin password is one password for all: every computer
  PreStage with a local admin account that a run creates or updates gets it,
  also when the destination has another one, and Preview says so on each row.
  A policy that sets a local account
  password is created with a placeholder and never updated (its password
  can’t be read); change it in Jamf Pro. SMTP, single sign-on and webhook
  passwords must be re-entered on the destination.
- **Blueprints with a hidden password**: Jamf returns a Wi-Fi password, and an
  EAP network’s user name, password and outer identity, as asterisks. Such a
  Blueprint is Blocked when it would be created or updated, with the payload
  named; set it up in Jamf Pro. When it’s the same on both tenants apart from
  those values, it shows as Unchanged with a note that hidden passwords can’t
  be compared.
- **Inventory**: computers and mobile devices are out of scope, so static
  groups are created empty.
- FileVault escrow profiles, Apple School Manager classes and patch-service
  extension attributes are Blocked by design.
- **The accounts that keep the destination reachable**: a copy never changes
  the account the destination’s direct connection signs in with, or a
  destination Jamf Pro account or group with full access and the
  Administrator privilege set; Preview shows them as Blocked, with the reason.

## Using the app

1. Add both tenants in **Settings › Connections** (mark the source tenant
   **Protected** so it can never be wiped).
2. Pick Source and Destination in the sidebar, choose object types (Check All
   / Uncheck All), then click **Preview** (⇧⌘P). Preview only reads, so
   **Stop** (⌘.) next to its progress ends it at once; **Preview Again** starts over.
3. Review the plan. Preview opens on a **Summary** page: totals per outcome,
   and every planned type with its counts (the sidebar shows them too).
   Select a type to see its objects with their checkboxes, and an object to see
   its diff in the inspector. Uncheck anything to leave it out (Edit › Undo
   puts back checks changed since the last Preview). To copy one script:
   Uncheck All types → check Scripts → Preview → the toolbar’s **Select** menu
   › **Uncheck All Scripts** (or **Migration › Uncheck All in This Type**) →
   check the one script.
4. Click **Run** (⌘R) and confirm. Run carries out exactly what Preview showed:
   only the checked objects Preview marked to create, update or replace.
   Objects added later are left alone, and if an object, Settings › Secrets or
   the mappings changed since Preview, Run stops before writing it and asks for
   a new Preview. Stop a run (it then shows as stopped, with how far it got) or
   lose the connection, and **Resume Run** carries on with the same plan.
   The plan lives only while the app is open: after quitting, Preview again
   (what was already copied shows as Unchanged). Quitting during a run asks
   first, then stops after the object being written and saves the report.
   When Run is off, the reason shows at the top of the object list and at the
   bottom of the window.
5. After a run that carried out its whole plan, the window says **Run
   Finished** with the counts. **Show Results** (or **Migration › Show Last
   Run Results**) opens the run’s results again, read-only; **Preview Again**
   plans the next run.

![The Run confirmation: copy to the destination tenant, with the counts to create, update, leave unchanged and blocked, and a Copy 2 Changes button](docs/screenshot-confirm.png)

Jamf sometimes answers a PreStage update with a server error although it saved
the change. The app then reads the PreStage back: the same as planned counts as
updated, with a note in the report; anything else counts as failed. When it
can’t be read back, the PreStage shows as **Not Confirmed**: the update may have
been saved, and **Resume Run** checks it again.

Every run, also a stopped one, saves a report to the **Run Reports** folder;
**Show Report in Finder** opens it from the run window, Clone Tenant’s Run
step or the end of a wipe; when a report couldn’t be saved, those places say
why. Turn on **Settings ›
Export** to save every source payload and every written payload per run;
passwords, password hashes, Settings › Secrets values and license serial
numbers are replaced by `<redacted>` in those files, and in Wipe Tenant’s
backup. Everything else, script contents included, is kept as it is.

### Clone Tenant

The toolbar’s **Clone Tenant** button runs the guided flow: Connect (checks
that both tenants answer and can read every selected type; write permissions
can’t be checked without writing) → Prepare (manual checklist, ADE and
distribution point mapping, secrets) → Preview → Run → **Verify**, which plans
again and shows that a second run would write nothing. The connection check,
Preview and Verify only read: **Stop** at the bottom of the wizard ends them, and
**Close** stops them too. Close is off only while a run writes.

### Delete mode and Wipe Tenant

**⌘D**, **Migration › Enter Delete Mode** or the toolbar’s Copy/Delete switch
turns on delete mode for the session (the app always starts in Copy): a red
banner names the tenant and offers **Switch to Copy**, Run turns red, and every
run confirms with the tenant name and counts. In delete mode the toolbar’s red
**Wipe Tenant** button deletes every selected object type from a tenant behind
gates that must all pass, in order: delete mode is on, the tenant isn’t
Protected, a Preview, a verified backup made for that Preview (skippable only
through an extra confirmation; a new Preview or another selection needs a new
backup), and typing the tenant’s name. **Stop** ends the Preview or the backup;
a stopped backup is removed, so the backup gate stays closed until a complete
one is made. Deletes run in
reverse dependency order, retry objects held by dependencies, and end with a
report of anything left behind, with Jamf Pro’s reason. Delete mode never
removes the account a direct connection signs in with, a Jamf Pro account or
group with full access and the Administrator privilege set, or an account with
group-based access that is a member of such a group; each account is checked
again right before its delete. An account whose access is a Custom privilege
set is not kept, even if that set holds every privilege: keep such an account
out of the selection. A delete plan that includes Jamf user accounts is
blocked when it would leave the tenant without an account with full access and
the Administrator privilege set, or when it can’t tell because some access
couldn’t be read.

### Demo Mode

**Try Demo Mode** in the sidebar (shown while no tenants are added) or
**Connection › Demo Mode** swaps your
tenants for two made-up ones, Contoso Source (Demo) and Contoso Destination
(Demo), so you can try every flow without a Jamf tenant. Demo Mode never reads
your Keychain or Settings › Secrets, and its run reports, journals, backups and
exports go to a temporary folder.

### Guided Tour

A short tour starts on first launch and walks through the workflow; replay it
from **Help › Guided Tour**.

### Updates

At launch, at most once a day, the app asks GitHub for the latest release and
offers it once, with its release notes and a download of the zip. **Jamf
Migrator › Check for Updates…** checks on demand; **Settings › Updates** turns
the daily check off. The app is sandboxed and can’t replace itself: save the
zip, quit, and swap the app in Applications.

### Menus

- **View**: **Show Sidebar** / **Hide Sidebar** (⌃⌘S).
- **Connection**: Source and Destination (or the tenant in delete mode),
  **Edit Tenants…** and **Demo Mode**.
- **Migration**: **Enter Delete Mode** / **Leave Delete Mode** (⌘D),
  **Preview** (⇧⌘P), **Run** (⌘R), **Show Last Run Results**, **Check All
  Object Types** / **Uncheck All Object Types**, **Check All in This Type** /
  **Uncheck All in This Type** (the type on screen), **Clone Tenant…** (in
  Copy) and **Wipe Tenant…** (in delete mode).

### Settings

- **Connections**: your tenants and whether each one is Protected.
- **Secrets**: the passwords the API never returns (directory binding, LDAP,
  file share read/write and read-only, PreStage admin, PreStage Recovery
  Lock).
- **Export**: save payloads during runs.
- **Updates**: the daily update check.

## Activity log and files

- **Activity log**: **Window › Activity Log** (⇧⌘L) shows every sign-in,
  request and run problem as it happens, with secrets removed. It is kept in
  memory; **File › Export Activity Log for Bug Report…** saves it with
  identifiers masked, **Export Activity Log Unmasked…** without.
- Tenants, journals, backups, exports and run reports:
  `~/Library/Containers/be.jordythery.jamfmigrator/Data/Library/Application Support/JamfMigrator/`
- Settings (the Source and Destination, the type selection, Settings › Export
  and the mappings) are kept in the app’s preferences; secrets in the Keychain.

## Network and sandbox

The app contacts only:

- `us.api.jamfcloud.com`, `eu.api.jamfcloud.com` or `apac.api.jamfcloud.com`
  (the tenant's region) for the Jamf Platform API
- each tenant’s own Jamf Pro server, for a direct connection
- `api.github.com` and GitHub’s release downloads, for the update check
- the Self Service icon addresses the source tenant returns (Jamf’s icon
  CDN), over https only, to copy icons

The app is sandboxed: outgoing network connections, and files you choose in a
Save panel (Verify's report).

## Building

Open `JamfMigrator.xcodeproj` in Xcode 26 or later and build the
`JamfMigrator` scheme (⌘R); ⌘U runs the unit tests. The app’s only package
dependency is [JTKit](https://github.com/JordyThery/JTKit), the shared package
of these apps. Resolving it also downloads Microsoft’s MSAL, which JTKit uses
for Intune sign-in and which this app doesn’t link or ship.

## Permissions

Permissions are set per tenant: on the API integration in Jamf Account for a
Jamf Platform API connection, or on the Jamf Pro API role (or the user
account) for a direct connection. Jamf Migrator only needs them for the object
types you copy, so every one is optional: a missing permission only blocks the
types that need it, and the **Clone Tenant** wizard’s Connect step names any
type a tenant can’t read. The source needs Read; the destination needs Read,
Create and Update, plus Delete for delete mode and Wipe Tenant. Both tenants
also need Read on the types a copied type refers to (sites, categories, groups
and so on), to match them by name.

### Jamf Platform API (Jamf Account)

<details>
<summary>All Jamf Platform API permissions</summary>

| Permission | Needed for | Endpoint |
|---|---|---|
| Sites — Read, Create, Update, Delete (`sites:read`, `sites:create`, `sites:update`, `sites:delete`) | Optional. Copying sites; most types also read them | `GET proclassic/sites`, `POST …/sites/id/0` |
| Categories — Read, Create, Update, Delete (`categories:read`, `categories:create`, `categories:update`, `categories:delete`) | Optional. Copying categories; scripts, packages, profiles, apps, printers, policies and patch titles also read them. Listing them needs both `categories:read` and Self Service configuration — Read (`self-service:read`) | `GET pro/v1/categories`, `POST pro/v1/categories` |
| Buildings — Read, Create, Update, Delete (`buildings:read`, `buildings:create`, `buildings:update`, `buildings:delete`) | Optional. Copying buildings; PreStages also read them | `GET pro/v1/buildings`, `POST pro/v1/buildings` |
| Departments — Read, Create, Update, Delete (`departments:read`, `departments:create`, `departments:update`, `departments:delete`) | Optional. Copying departments; PreStages also read them | `GET pro/v1/departments`, `POST pro/v1/departments` |
| Network segments — Read, Create, Update, Delete (`network-segments:read`, `network-segments:create`, `network-segments:update`, `network-segments:delete`) | Optional. Copying network segments; policies also read them | `GET proclassic/networksegments`, `POST …/networksegments/id/0` |
| Device extension attributes — Read, Create, Update, Delete (`extension-attributes:read`, `extension-attributes:create`, `extension-attributes:update`, `extension-attributes:delete`) | Optional. Copying computer and mobile device extension attributes; smart groups and advanced computer searches also read them | `GET pro/v1/computer-extension-attributes`, `GET pro/v1/mobile-device-extension-attributes` |
| User extension attributes — Read, Create, Update, Delete (`user-extension-attributes:read`, `user-extension-attributes:create`, `user-extension-attributes:update`, `user-extension-attributes:delete`) | Optional. Copying user extension attributes | `GET proclassic/userextensionattributes`, `POST …/userextensionattributes/id/0` |
| Scripts — Read, Create, Update, Delete (`scripts:read`, `scripts:create`, `scripts:update`, `scripts:delete`) | Optional. Copying scripts; policies also read them | `GET pro/v1/scripts`, `POST pro/v1/scripts` |
| Packages — Read, Create, Update, Delete (`packages:read`, `packages:create`, `packages:update`, `packages:delete`) | Optional. Copying package records; policies, patch titles and Computer PreStages also read them | `GET pro/v1/packages`, `POST pro/v1/packages` |
| Distribution points — Read, Create, Update, Delete (`distribution-points:read`, `distribution-points:create`, `distribution-points:update`, `distribution-points:delete`) | Optional. Copying distribution points; Clone Tenant’s Prepare step maps them; policies and Computer PreStages also read them | `GET pro/v1/distribution-points`, `POST pro/v1/distribution-points` |
| LDAP / cloud IdP — Read, Create, Update, Delete (`ldap-servers:read`, `ldap-servers:create`, `ldap-servers:update`, `ldap-servers:delete`) | Optional. Copying LDAP servers; Jamf user and group accounts also read them | `GET proclassic/ldapservers`, `POST …/ldapservers/id/0` |
| Admin account — Read, Create, Update, Delete (`accounts:read`, `accounts:create`, `accounts:update`, `accounts:delete`) | Optional. Copying Jamf Pro user and group accounts; delete mode and Wipe Tenant read them to keep the administrator accounts | `GET pro/v1/accounts`, `GET proclassic/accounts` |
| Users — Read, Create, Update, Delete (`users:read`, `users:create`, `users:update`, `users:delete`) | Optional. Copying users; user groups also read them | `GET proclassic/users`, `POST …/users/id/0` |
| User groups — Read, Create, Update, Delete (`user-groups:read`, `user-groups:create`, `user-groups:update`, `user-groups:delete`) | Optional. Copying smart and static user groups; classes also read them | `GET proclassic/usergroups`, `POST …/usergroups/id/0` |
| Directory bindings — Read, Create, Update, Delete (`directory-bindings:read`, `directory-bindings:create`, `directory-bindings:update`, `directory-bindings:delete`) | Optional. Copying directory bindings | `GET proclassic/directorybindings`, `POST …/directorybindings/id/0` |
| Software update servers — Read, Create, Update, Delete (`software-update-servers:read`, `software-update-servers:create`, `software-update-servers:update`, `software-update-servers:delete`) | Optional. Copying software update servers | `GET proclassic/softwareupdateservers`, `POST …/softwareupdateservers/id/0` |
| Device groups — Read, Create, Update, Delete (`device-groups:read`, `device-groups:create`, `device-groups:update`, `device-groups:delete`) | Optional. Copying smart and static computer and mobile device groups; profiles, apps, policies, classes, webhooks, Blueprints and Compliance Benchmarks also read them | `GET pro/v3/computer-groups/smart-groups`, `GET pro/v2/mobile-device-groups/static-groups` |
| Advanced device searches — Read, Create, Update, Delete (`advanced-device-searches:read`, `advanced-device-searches:create`, `advanced-device-searches:update`, `advanced-device-searches:delete`) | Optional. Copying advanced computer and mobile device searches | `GET proclassic/advancedcomputersearches`, `GET pro/v1/advanced-mobile-device-searches` |
| Advanced user searches — Read, Create, Update, Delete (`advanced-user-searches:read`, `advanced-user-searches:create`, `advanced-user-searches:update`, `advanced-user-searches:delete`) | Optional. Copying advanced user searches | `GET proclassic/advancedusersearches`, `POST …/advancedusersearches/id/0` |
| Configuration profiles — Read, Create, Update, Delete (`configuration-profiles:read`, `configuration-profiles:create`, `configuration-profiles:update`, `configuration-profiles:delete`) | Optional. Copying macOS and mobile device configuration profiles; Onboarding and PreStages also read them | `GET proclassic/osxconfigurationprofiles`, `GET proclassic/mobiledeviceconfigurationprofiles` |
| Apps — Read, Create, Update, Delete (`applications:read`, `applications:create`, `applications:update`, `applications:delete`) | Optional. Copying Mac apps, mobile device apps and App Installers; Onboarding also reads them | `GET proclassic/macapplications`, `GET pro/v1/app-installers/deployments` |
| eBooks — Read, Create, Update, Delete (`ebooks:read`, `ebooks:create`, `ebooks:update`, `ebooks:delete`) | Optional. Copying eBooks | `GET proclassic/ebooks`, `POST …/ebooks/id/0` |
| Classes — Read, Create, Update, Delete (`classes:read`, `classes:create`, `classes:update`, `classes:delete`) | Optional. Copying classes | `GET proclassic/classes`, `POST …/classes/id/0` |
| Restricted software — Read, Create, Update, Delete (`restricted-software:read`, `restricted-software:create`, `restricted-software:update`, `restricted-software:delete`) | Optional. Copying restricted software | `GET proclassic/restrictedsoftware`, `POST …/restrictedsoftware/id/0` |
| Licensed software — Read, Create, Update, Delete (`licensed-software:read`, `licensed-software:create`, `licensed-software:update`, `licensed-software:delete`) | Optional. Copying licensed software | `GET proclassic/licensedsoftware`, `POST …/licensedsoftware/id/0` |
| Printers — Read, Create, Update, Delete (`printers:read`, `printers:create`, `printers:update`, `printers:delete`) | Optional. Copying printers; policies also read them | `GET proclassic/printers`, `POST …/printers/id/0` |
| Dock items — Read, Create, Update, Delete (`dock-items:read`, `dock-items:create`, `dock-items:update`, `dock-items:delete`) | Optional. Copying Dock items; policies also read them | `GET proclassic/dockitems`, `POST …/dockitems/id/0` |
| Policies — Read, Create, Update, Delete (`policies:read`, `policies:create`, `policies:update`, `policies:delete`) | Optional. Copying policies; Onboarding also reads them | `GET proclassic/policies`, `POST …/policies/id/0` |
| Patch titles — Read, Create, Update, Delete (`patch-management-software-titles:read`, `patch-management-software-titles:create`, `patch-management-software-titles:update`, `patch-management-software-titles:delete`) | Optional. Copying patch management titles; patch policies also read them | `GET pro/v3/patch-software-title-configurations`, `POST proclassic/patchsoftwaretitles/id/0` |
| Internal patch sources — Read (`patch-internal-source:read`) | Optional. Subscribing the destination to a new patch title | `GET proclassic/patchinternalsources` |
| External patch sources — Read (`patch-external-source:read`) | Optional. Subscribing the destination to a new patch title | `GET proclassic/patchexternalsources` |
| Patch policies — Read, Create, Update, Delete (`patch-policies:read`, `patch-policies:create`, `patch-policies:update`, `patch-policies:delete`) | Optional. Copying patch policies | `GET proclassic/patchpolicies`, `POST …/patchpolicies/softwaretitleconfig/id/…` |
| Enrollment customization — Read, Create, Update, Delete (`enrollment-customization:read`, `enrollment-customization:create`, `enrollment-customization:update`, `enrollment-customization:delete`) | Optional. Copying enrollment customizations; PreStages also read them | `GET pro/v2/enrollment-customizations`, `POST pro/v2/enrollment-customizations` |
| PreStage enrollments — Read, Create, Update, Delete (`prestage-enrollments:read`, `prestage-enrollments:create`, `prestage-enrollments:update`, `prestage-enrollments:delete`) | Optional. Copying computer and mobile device PreStages | `GET pro/v3/computer-prestages`, `GET pro/v3/mobile-device-prestages` |
| Automated Device Enrollment connection — Read (`device-enrollment-program-instances:read`) | Optional. Clone Tenant’s Prepare step, mapping ADE instances | `GET pro/v1/device-enrollments` |
| Blueprints — Read, Create, Update, Delete, Deploy (`blueprints:read`, `blueprints:create`, `blueprints:update`, `blueprints:delete`, `blueprints:deploy`) | Optional. Copying Blueprints; Deploy when the Blueprint is deployed on the source | `GET blueprints/v1/blueprints`, `POST …/blueprints/{id}/deploy` |
| Compliance Benchmarks — Read, Create, Delete (`compliance-benchmarks:read`, `compliance-benchmarks:create`, `compliance-benchmarks:delete`) | Optional. Copying Compliance Benchmarks; Delete also to replace a changed one | `GET compliance-benchmarks/v1/benchmarks`, `POST compliance-benchmarks/v1/benchmarks` |
| Webhooks — Read, Create, Update, Delete (`webhooks:read`, `webhooks:create`, `webhooks:update`, `webhooks:delete`) | Optional. Copying webhooks | `GET proclassic/webhooks`, `POST …/webhooks/id/0` |
| Device check-in configuration — Read, Update (`computer-check-in:read`, `computer-check-in:update`) | Optional. Copying check-in settings | `GET pro/v3/check-in`, `PUT pro/v3/check-in` |
| Device inventory collection settings — Read, Update (`computer-inventory-collection-settings:read`, `computer-inventory-collection-settings:update`) | Optional. Copying inventory collection settings | `GET pro/v2/computer-inventory-collection-settings`, `PATCH …` |
| SMTP — Read, Update (`smtp-server:read`, `smtp-server:update`) | Optional. Copying the SMTP server | `GET pro/v2/smtp-server`, `PUT pro/v2/smtp-server` |
| Self Service configuration — Read, Update (`self-service:read`, `self-service:update`) | Optional. Copying Self Service settings; listing categories also needs Read | `GET pro/v1/self-service/settings`, `PUT …` |
| Re-enrollment settings — Read, Update (`re-enrollment:read`, `re-enrollment:update`) | Optional. Copying re-enrollment settings | `GET pro/v1/reenrollment`, `PUT pro/v1/reenrollment` |
| Local Admin Passwords (LAPS) — Update (`local-admin-passwords:update`) | Optional. Copying LAPS settings; Jamf asks for Update also to read them | `GET pro/v2/local-admin-password/settings`, `PUT …` |
| Onboarding configuration — Read, Update (`onboarding:read`, `onboarding:update`) | Optional. Copying Onboarding | `GET pro/v1/onboarding`, `PUT pro/v1/onboarding` |
| Single Sign-On — Read, Update (`sso-settings:read`, `sso-settings:update`) | Optional. Copying single sign-on settings | `GET pro/v3/sso`, `PUT pro/v3/sso` |

</details>

Self Service icons are uploaded to the destination with `POST pro/v1/icon`. For that upload, Jamf names no capability in the Platform API’s Jamf Pro reference (Jamf names none).

### Jamf Pro (direct connection)

<details>
<summary>All Jamf Pro privileges</summary>

| Permission | Needed for | Endpoint |
|---|---|---|
| Read Sites, Create Sites, Update Sites, Delete Sites | Optional. Copying sites; most types also read them | `GET JSSResource/sites`, `POST …/sites/id/0` |
| Read Categories, Create Categories, Update Categories, Delete Categories | Optional. Copying categories; scripts, packages, profiles, apps, printers, policies and patch titles also read them | `GET api/v1/categories`, `POST api/v1/categories` |
| Read Buildings, Create Buildings, Update Buildings, Delete Buildings | Optional. Copying buildings; PreStages also read them | `GET api/v1/buildings`, `POST api/v1/buildings` |
| Read Departments, Create Departments, Update Departments, Delete Departments | Optional. Copying departments; PreStages also read them | `GET api/v1/departments`, `POST api/v1/departments` |
| Read Network Segments, Create Network Segments, Update Network Segments, Delete Network Segments | Optional. Copying network segments; policies also read them | `GET JSSResource/networksegments`, `POST …/networksegments/id/0` |
| Read Computer Extension Attributes, Create Computer Extension Attributes, Update Computer Extension Attributes, Delete Computer Extension Attributes | Optional. Copying computer extension attributes; smart computer groups and advanced computer searches also read them | `GET api/v1/computer-extension-attributes`, `POST …` |
| Read Mobile Device Extension Attributes, Create Mobile Device Extension Attributes, Update Mobile Device Extension Attributes, Delete Mobile Device Extension Attributes | Optional. Copying mobile device extension attributes; smart mobile device groups also read them | `GET api/v1/mobile-device-extension-attributes`, `POST …` |
| Read User Extension Attributes, Create User Extension Attributes, Update User Extension Attributes, Delete User Extension Attributes | Optional. Copying user extension attributes | `GET JSSResource/userextensionattributes`, `POST …/id/0` |
| Read Scripts, Create Scripts, Update Scripts, Delete Scripts | Optional. Copying scripts; policies also read them | `GET api/v1/scripts`, `POST api/v1/scripts` |
| Read Packages, Create Packages, Update Packages, Delete Packages | Optional. Copying package records; policies, patch titles and Computer PreStages also read them | `GET api/v1/packages`, `POST api/v1/packages` |
| Read Distribution Points, Create Distribution Points, Update Distribution Points, Delete Distribution Points | Optional. Copying distribution points (Update also needs Read); Clone Tenant’s Prepare step maps them | `GET api/v1/distribution-points`, `POST api/v1/distribution-points` |
| Read LDAP Servers, Create LDAP Servers, Update LDAP Servers, Delete LDAP Servers | Optional. Copying LDAP servers; Jamf user and group accounts also read them | `GET JSSResource/ldapservers`, `POST …/ldapservers/id/0` |
| Read Accounts, Create Accounts, Update Accounts, Delete Accounts | Optional. Copying Jamf Pro user and group accounts; delete mode and Wipe Tenant read them to keep the administrator accounts | `GET api/v1/accounts`, `GET JSSResource/accounts` |
| Read User, Create User, Update User, Delete User | Optional. Copying users; user groups also read them | `GET JSSResource/users`, `POST …/users/id/0` |
| Read Smart User Groups, Create Smart User Groups, Update Smart User Groups, Delete Smart User Groups | Optional. Copying user groups (with the static ones); classes also read them | `GET JSSResource/usergroups`, `POST …/usergroups/id/0` |
| Read Static User Groups, Create Static User Groups, Update Static User Groups, Delete Static User Groups | Optional. Copying user groups (with the smart ones); classes also read them | `GET JSSResource/usergroups`, `POST …/usergroups/id/0` |
| Read Directory Bindings, Create Directory Bindings, Update Directory Bindings, Delete Directory Bindings | Optional. Copying directory bindings | `GET JSSResource/directorybindings`, `POST …/id/0` |
| Read Software Update Servers, Create Software Update Servers, Update Software Update Servers, Delete Software Update Servers | Optional. Copying software update servers | `GET JSSResource/softwareupdateservers`, `POST …/id/0` |
| Read Smart Computer Groups, Create Smart Computer Groups, Update Smart Computer Groups, Delete Smart Computer Groups | Optional. Copying smart computer groups; profiles, Mac apps, policies and webhooks also read them | `GET api/v3/computer-groups/smart-groups`, `POST …` |
| Read Static Computer Groups, Create Static Computer Groups, Update Static Computer Groups, Delete Static Computer Groups | Optional. Copying static computer groups; profiles, Mac apps, policies and webhooks also read them | `GET api/v3/computer-groups/static-groups`, `POST …` |
| Read Smart Mobile Device Groups, Create Smart Mobile Device Groups, Update Smart Mobile Device Groups, Delete Smart Mobile Device Groups | Optional. Copying smart mobile device groups; profiles and apps also read them | `GET api/v2/mobile-device-groups/smart-groups`, `POST …` |
| Read Static Mobile Device Groups, Create Static Mobile Device Groups, Update Static Mobile Device Groups, Delete Static Mobile Device Groups | Optional. Copying static mobile device groups; profiles, apps and classes also read them | `GET api/v2/mobile-device-groups/static-groups`, `POST …` |
| Read Advanced Computer Searches, Create Advanced Computer Searches, Update Advanced Computer Searches, Delete Advanced Computer Searches | Optional. Copying advanced computer searches | `GET JSSResource/advancedcomputersearches`, `POST …/id/0` |
| Read Advanced Mobile Device Searches, Create Advanced Mobile Device Searches, Update Advanced Mobile Device Searches, Delete Advanced Mobile Device Searches | Optional. Copying advanced mobile device searches | `GET api/v1/advanced-mobile-device-searches`, `POST …` |
| Read Advanced User Searches, Create Advanced User Searches, Update Advanced User Searches, Delete Advanced User Searches | Optional. Copying advanced user searches | `GET JSSResource/advancedusersearches`, `POST …/id/0` |
| Read macOS Configuration Profiles, Create macOS Configuration Profiles, Update macOS Configuration Profiles, Delete macOS Configuration Profiles | Optional. Copying macOS configuration profiles; Onboarding and Computer PreStages also read them | `GET JSSResource/osxconfigurationprofiles`, `POST …/id/0` |
| Read iOS Configuration Profiles, Create iOS Configuration Profiles, Update iOS Configuration Profiles, Delete iOS Configuration Profiles | Optional. Copying mobile device configuration profiles; Mobile device PreStages also read them | `GET JSSResource/mobiledeviceconfigurationprofiles`, `POST …/id/0` |
| Read Mac Applications, Create Mac Applications, Update Mac Applications, Delete Mac Applications | Optional. Copying Mac apps and App Installers; Onboarding also reads them | `GET JSSResource/macapplications`, `GET api/v1/app-installers/deployments` |
| Read Mobile Device Applications, Create Mobile Device Applications, Update Mobile Device Applications, Delete Mobile Device Applications | Optional. Copying mobile device apps | `GET JSSResource/mobiledeviceapplications`, `POST …/id/0` |
| Read eBooks, Create eBooks, Update eBooks, Delete eBooks | Optional. Copying eBooks | `GET JSSResource/ebooks`, `POST …/ebooks/id/0` |
| Read Classes, Create Classes, Update Classes, Delete Classes | Optional. Copying classes | `GET JSSResource/classes`, `POST …/classes/id/0` |
| Read Restricted Software, Create Restricted Software, Update Restricted Software, Delete Restricted Software | Optional. Copying restricted software | `GET JSSResource/restrictedsoftware`, `POST …/id/0` |
| Read Licensed Software, Create Licensed Software, Update Licensed Software, Delete Licensed Software | Optional. Copying licensed software | `GET JSSResource/licensedsoftware`, `POST …/id/0` |
| View License Serial Numbers | Optional. On the source, so licensed software keeps its serial numbers | `GET JSSResource/licensedsoftware/id/…` |
| Read Printers, Create Printers, Update Printers, Delete Printers | Optional. Copying printers; policies also read them | `GET JSSResource/printers`, `POST …/printers/id/0` |
| Read Dock Items, Create Dock Items, Update Dock Items, Delete Dock Items | Optional. Copying Dock items; policies also read them | `GET JSSResource/dockitems`, `POST …/dockitems/id/0` |
| Read Policies, Create Policies, Update Policies, Delete Policies | Optional. Copying policies; Onboarding also reads them | `GET JSSResource/policies`, `POST …/policies/id/0` |
| Read Patch Management Software Titles, Create Patch Management Software Titles, Update Patch Management Software Titles, Delete Patch Management Software Titles | Optional. Copying patch management titles; patch policies also read them | `GET api/v3/patch-software-title-configurations`, `POST JSSResource/patchsoftwaretitles/id/0` |
| Read Patch Internal Source, Read Patch External Source | Optional. Subscribing the destination to a new patch title | `GET JSSResource/patchinternalsources`, `GET JSSResource/patchexternalsources` |
| Read Patch Policies, Create Patch Policies, Update Patch Policies, Delete Patch Policies | Optional. Copying patch policies | `GET JSSResource/patchpolicies`, `POST …/patchpolicies/softwaretitleconfig/id/…` |
| Read Enrollment Customizations, Create Enrollment Customizations, Update Enrollment Customizations, Delete Enrollment Customizations | Optional. Copying enrollment customizations (Delete also needs Read); PreStages also read them | `GET api/v2/enrollment-customizations`, `POST …` |
| Read Computer PreStage Enrollments, Create Computer PreStage Enrollments, Update Computer PreStage Enrollments, Delete Computer PreStage Enrollments | Optional. Copying Computer PreStages | `GET api/v3/computer-prestages`, `POST api/v3/computer-prestages` |
| Read Mobile Device PreStage Enrollments, Create Mobile Device PreStage Enrollments, Update Mobile Device PreStage Enrollments, Delete Mobile Device PreStage Enrollments | Optional. Copying Mobile device PreStages | `GET api/v3/mobile-device-prestages`, `POST api/v3/mobile-device-prestages` |
| Read Device Enrollment Program Instances | Optional. Clone Tenant’s Prepare step, mapping ADE instances | `GET api/v1/device-enrollments` |
| Read Webhooks, Create Webhooks, Update Webhooks, Delete Webhooks | Optional. Copying webhooks | `GET JSSResource/webhooks`, `POST …/webhooks/id/0` |
| Read Computer Check-In, Update Computer Check-In | Optional. Copying check-in settings | `GET api/v3/check-in`, `PUT api/v3/check-in` |
| Read Computer Inventory Collection Settings, Update Computer Inventory Collection Settings | Optional. Copying inventory collection settings | `GET api/v2/computer-inventory-collection-settings`, `PATCH …` |
| Read SMTP Server, Update SMTP Server | Optional. Copying the SMTP server | `GET api/v2/smtp-server`, `PUT api/v2/smtp-server` |
| Read Self Service, Update Self Service | Optional. Copying Self Service settings | `GET api/v1/self-service/settings`, `PUT …` |
| Read Re-enrollment, Update Re-enrollment | Optional. Copying re-enrollment settings | `GET api/v1/reenrollment`, `PUT api/v1/reenrollment` |
| Update Local Admin Password Settings, Read User-Initiated Enrollment | Optional. Copying LAPS settings; Jamf asks for both also to read them | `GET api/v2/local-admin-password/settings`, `PUT …` |
| Read Onboarding Configuration, Update Onboarding Configuration | Optional. Copying Onboarding | `GET api/v1/onboarding`, `PUT api/v1/onboarding` |
| Read SSO Settings, Update SSO Settings | Optional. Copying single sign-on settings | `GET api/v3/sso`, `PUT api/v3/sso` |

</details>

Self Service icons are uploaded to the destination with `POST api/v1/icon`, which needs any one of these privileges (Jamf Pro 11.35.0’s API reference): **Create Self Service Bookmarks**, **Update Self Service Bookmarks**, **Update Self Service** or **Update Mobile Device Self Service**. Without one, the policy or app is still copied, without its icon, and the run report says so.

Full detail per object type, with the types each one also reads and the
exceptions: [docs/permissions.md](docs/permissions.md).

## Credits

Based on [Replicator](https://github.com/jamf/Replicator), © 2017 Jamf
Professional Services, MIT license; see
[THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).

## Support

If Jamf Migrator saves you time, you can
[buy me a coffee](https://buymeacoffee.com/jordythery). ☕️

## Disclaimer

This tool is provided as-is, without warranty of any kind. Use it at your own risk. This is a personal project. It is not affiliated with or endorsed by my employer or Jamf. Issues and pull requests are appreciated. Support is best-effort.

## License

MIT — see [LICENSE](LICENSE). Based on Replicator, © 2017 Jamf Professional Services.
