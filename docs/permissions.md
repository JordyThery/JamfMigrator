# Permissions

Jamf Migrator only needs the permissions for the object types you copy.
This page lists them per type, so you can give each tenant’s API
integration, API role or user account the least it needs. The summary, one
row per permission, is in the README’s
[Permissions](../README.md#permissions) section.

## How to read this page

Each tenant connects one of two ways (see [Connections](../README.md#connections)),
and the two name permissions differently:

- **Jamf Platform API**: an API integration in Jamf Account, granted
  *capabilities*. Each capability has actions such as Read, Create, Update and
  Delete. The API refers to them as `policies:read`, `policies:create`, and so on.
  Jamf Account shows each capability by its name in Jamf’s permissions map,
  e.g. `accounts` as **Admin account** and `applications` as **Apps**; the
  README’s table gives both.
- **Jamf Pro (direct connection)**: an API client with an API role, or a Jamf Pro user account,
  granted Jamf Pro *privileges* named `<Action> <group>`, e.g. **Read
  Policies** or **Create Policies**.

What each tenant needs depends on its role:

| Tenant | Actions | Used for |
|---|---|---|
| Source | Read | Listing and reading every object of the selected types |
| Destination | Read, Create, Update | Matching objects by name, comparing them in the dry run, and writing changes |
| Destination, delete mode or Wipe Tenant | Read, Delete | Listing the tenant and deleting objects |

The Wipe Tenant backup reads the tenant being wiped, so it needs no extra
permissions.

## Object types

For each type, grant the actions above on its **gateway capability** or its
**Jamf Pro privilege group**. A few types share one capability; granting it
once covers them all.

**Also reads** lists the types this type references: categories, sites,
groups and so on. The app lists those on **both tenants** to map ids from
the source to the destination, even when you aren’t copying them, so both
tenants need **Read** on them. If one of those reads is denied, the
whole type is blocked in the dry run.

| Step | Object type | Gateway capability | Jamf Pro privilege group | Also reads |
|---|---|---|---|---|
| 1 | Sites | `sites` | Sites | — |
| 2 | Categories | `categories` | Categories | — |
| 2 | Buildings | `buildings` | Buildings | — |
| 2 | Departments | `departments` | Departments | — |
| 2 | Network segments | `network-segments` | Network Segments | — |
| 3 | Computer extension attributes | `extension-attributes` | Computer Extension Attributes | — |
| 3 | Mobile device extension attributes | `extension-attributes` | Mobile Device Extension Attributes | — |
| 3 | User extension attributes | `user-extension-attributes` | User Extension Attributes | — |
| 4 | Scripts | `scripts` | Scripts | Categories |
| 4 | Packages | `packages` | Packages | Categories |
| 4 | Distribution points | `distribution-points` | Distribution Points | — |
| 5 | LDAP servers | `ldap-servers` | LDAP Servers | — |
| 5 | Jamf user accounts | `accounts` | Accounts | Sites, LDAP servers |
| 5 | Jamf group accounts | `accounts` | Accounts | Sites, LDAP servers |
| 5 | Users | `users` | User | Sites |
| 5 | User groups | `user-groups` | Smart User Groups, Static User Groups | Users, Sites |
| 5 | Directory bindings | `directory-bindings` | Directory Bindings | — |
| 5 | Software update servers | `software-update-servers` | Software Update Servers | — |
| 6 | Smart computer groups | `device-groups` | Smart Computer Groups | Sites, Computer extension attributes |
| 6 | Static computer groups | `device-groups` | Static Computer Groups | Sites |
| 6 | Smart mobile device groups | `device-groups` | Smart Mobile Device Groups | Sites, Mobile device extension attributes |
| 6 | Static mobile device groups | `device-groups` | Static Mobile Device Groups | Sites |
| 6 | Advanced computer searches | `advanced-device-searches` | Advanced Computer Searches | Sites, Computer extension attributes |
| 6 | Advanced mobile device searches | `advanced-device-searches` | Advanced Mobile Device Searches | Sites |
| 6 | Advanced user searches | `advanced-user-searches` | Advanced User Searches | Sites |
| 7 | macOS configuration profiles | `configuration-profiles` | macOS Configuration Profiles | Categories, Sites, Smart computer groups, Static computer groups |
| 7 | Mobile device configuration profiles | `configuration-profiles` | iOS Configuration Profiles | Categories, Sites, Smart mobile device groups, Static mobile device groups |
| 7 | Mac applications | `applications` | Mac Applications | Categories, Sites, Smart computer groups, Static computer groups |
| 7 | Mobile device applications | `applications` | Mobile Device Applications | Categories, Sites, Smart mobile device groups, Static mobile device groups |
| 7 | eBooks | `ebooks` | eBooks | Categories, Sites |
| 7 | Classes | `classes` | Classes | Sites, User groups, Static mobile device groups |
| 7 | Restricted software | `restricted-software` | Restricted Software | Sites, Smart computer groups, Static computer groups |
| 7 | Licensed software | `licensed-software` | Licensed Software | Sites |
| 7 | Printers | `printers` | Printers | Categories |
| 7 | Dock items | `dock-items` | Dock Items | — |
| 8 | Policies | `policies` | Policies | Categories, Sites, Smart computer groups, Static computer groups, Packages, Scripts, Printers, Dock items, Network segments, Distribution points |
| 8 | Patch management titles | `patch-management-software-titles` | Patch Management Software Titles | Categories, Sites, Packages |
| 8 | Patch policies | `patch-policies` | Patch Policies | Patch management titles, Smart computer groups, Static computer groups |
| 8 | App Installers | `applications` | Mac Applications | Categories, Sites, Smart computer groups |
| 9 | Enrollment customizations | `enrollment-customization` | Enrollment Customizations | Sites |
| 10 | Computer PreStages | `prestage-enrollments` | Computer PreStage Enrollments | Sites, Buildings, Departments, Packages, macOS configuration profiles, Enrollment customizations, Distribution points |
| 10 | Mobile device PreStages | `prestage-enrollments` | Mobile Device PreStage Enrollments | Sites, Buildings, Departments, Mobile device configuration profiles, Enrollment customizations |
| 11 | Blueprints | `blueprints` | — (gateway only) | Smart and static computer and mobile device groups, device groups — `device-groups:read` |
| 12 | Compliance Benchmarks | `compliance-benchmarks` | — (gateway only) | Smart and static computer and mobile device groups, device groups — `device-groups:read` |
| 13 | Webhooks | `webhooks` | Webhooks | Smart computer groups, Static computer groups |

### Settings

Settings exist exactly once per tenant, so they are only read and updated:
**Read** on the source, **Read** and **Update** on the destination. Delete
mode leaves them as they are.

| Settings | Gateway capability | Jamf Pro privilege group |
|---|---|---|
| Check-in settings | `computer-check-in` | Computer Check-In |
| Inventory collection settings | `computer-inventory-collection-settings` | Computer Inventory Collection Settings |
| SMTP server | `smtp-server` | SMTP Server |
| Self Service settings | `self-service` | Self Service |
| Re-enrollment settings | `re-enrollment` | Re-enrollment |
| LAPS settings | `local-admin-passwords` | Local Admin Password Settings |
| Onboarding | `onboarding` | Onboarding Configuration |
| Single sign-on | `sso-settings` | SSO Settings |

## Exceptions

- **Compliance Benchmarks** have no update endpoint. A changed benchmark is
  deleted and recreated, so the destination needs `compliance-benchmarks`
  **Delete** as well as Create, even when you’re only copying.
- **Blueprints** that are deployed (or out of date) on the source are
  deployed on the destination after they’re written, which needs `blueprints`
  **Deploy** on the destination. A Blueprint that isn’t deployed on the source
  is left undeployed.
- **Blueprints and Compliance Benchmarks** are only available through the
  Jamf Platform API gateway. They reference device groups by their platform id, so
  both tenants also need `device-groups` **Read**.
- **LAPS settings**: Jamf’s API spec requires the update permission even for
  reading them, so both tenants need `local-admin-passwords` **Update**. On a
  direct connection, both tenants need **Update Local Admin Password
  Settings** and **Read User-Initiated Enrollment**.
- **Onboarding** items point at policies, configuration profiles, Mac
  applications and App Installers, which are matched by name: both tenants
  also need **Read** on Policies, macOS configuration profiles, Mac
  applications and App Installers.
- **Delete mode and Wipe Tenant** read each Jamf Pro user account and group
  account before planning, to keep the signed-in account and every
  full-access administrator: the **Read** on accounts covers it.
- **Distribution points**: Jamf’s spec lists Read alongside Update for
  updating them. The destination has Read anyway.
- **Categories**: behind the gateway, listing categories needs
  `self-service` **Read** as well as `categories` **Read** (without it the
  list is refused). So does every type that refers to categories, such as
  scripts and policies: the check before Preview reads the category list for
  them. On a direct connection Read Categories is enough.
- **Enrollment customizations**: deleting one also needs **Read Enrollment
  Customizations** on a direct connection. Delete mode has Read anyway.
- **Patch management titles**: a new title is created by subscribing the
  destination to it from the same patch source, so the destination also
  needs **Read** on the patch sources: `patch-internal-source` and
  `patch-external-source`, or **Read Patch Internal Source** and **Read Patch
  External Source**. The patch source (an external one, by name) must exist
  on the destination; otherwise the title fails with a clear message.
- **Licensed software**: Jamf Pro has a separate **View License Serial
  Numbers** privilege. On a direct connection, grant it on the source as
  well; without it, the license serial numbers are likely not returned, and
  so not copied.
- **Self Service icons** of policies, Mac applications and mobile device
  applications are downloaded from the source and uploaded to the
  destination (`POST pro/v1/icon`, direct `POST api/v1/icon`). On a direct
  connection the upload needs any one of these privileges (Jamf Pro
  11.35.0’s API reference): **Create Self Service Bookmarks**, **Update Self
  Service Bookmarks**, **Update Self Service** or **Update Mobile Device Self
  Service**. Over the Platform API, Jamf names no capability for it (Jamf
  names none). Without the access, the policy or app is still copied,
  without its icon, and the run report says so.

## Clone Tenant wizard

The Prepare step maps ADE instances and distribution points between the
tenants. It reads both on both tenants:

| Reads | Gateway capability | Jamf Pro privilege |
|---|---|---|
| ADE instances | `device-enrollment-program-instances` | Read Device Enrollment Program Instances |
| Distribution points | `distribution-points` | Read Distribution Points |

Both are optional: without them, the Prepare step has nothing to map.

The Connect step checks each selected type by reading its list on both
tenants, and names the types a tenant can’t read. It can’t detect a
missing Create, Update or Delete permission without writing. Those show up
as failed objects in the run report, with Jamf’s error.

## Sources

The permissions are taken from the `x-required-privileges` of every
endpoint the app calls, in the API specs Jamf publishes in
[jamfplatform-go-sdk](https://github.com/jamf/jamfplatform-go-sdk) (checked
on Jamf Pro API 11.33.0, Classic API 11.32.0, Blueprints and Compliance
Benchmarks; the unit tests compare every endpoint the app calls with the
SDK's Jamf Pro and Classic API 11.32.0 specs). They are checked against the
API reference on the [Jamf developer portal](https://developer.jamf.com),
through the portal's MCP server, for each of those calls:

- **Gateway capabilities**: every one is confirmed by the portal’s Platform
  API specs.
- **Jamf Pro privileges, Jamf Pro API types**: confirmed by the portal’s
  Jamf Pro API reference, except for **App Installers**. The portal doesn’t
  document their endpoints, so the Mac Applications privilege group comes
  from Jamf’s SDK spec alone.
- **Jamf Pro privileges, Classic API types**: neither source names them;
  both list only gateway capabilities. Their privilege groups were matched by
  name.

Every privilege on this page exists in the privilege list of a Jamf Pro 11.32
instance. The live checks copy their test objects on Jamf Pro 11.34.0 and
11.35.0 beta 1 with these permissions; the page hasn't been checked again
against those versions' full privilege lists.
