# Jamf Migrator: roadmap

Ideas for later releases. Nothing here is decided until the owner picks it.

## Design ideas from the design review of 2026-12-23

- **Ask before dropping a Preview:** switching mode or tenant drops the Preview and the objects unchecked by hand without asking. Ask "Discard Preview?" only when something was changed by hand or a run can resume. The tenant pickers are JTKit's, so this needs a JTKit hook first.
- **Clone Tenant and Wipe Tenant in their own window:** they are long multi-step sheets. For now they stay sheets; later perhaps an object list in the Preview step.
- **Step names in the sidebar:** the headings say "Step 1" to "Step 13"; add a short name to each ("Step 2 · Organization").
- **Say once why Run is off:** the reason shows at the top of the object list and in the bottom bar. Drop the bottom bar (its UI test `run-blocked-bottom` changes with it).
- **Shorter Guided Tour cards:** trim each card to one or two sentences.

## From the code review of 2026-12-23

- **Enrollment customization panes:** copy the single sign-on, LDAP and text panes (`pro/v1/enrollment-customization/{id}/all|sso|ldap|text`) with the customization, and its branding image. Today only the customization itself is copied, with a warning.
- **Custom privilege sets of Jamf Pro user accounts:** the Jamf Pro API has no privilege list; read and write it over the Classic API (`accounts/userid`) so a Custom account arrives with its privileges. Today it is copied with a warning.
- **Disk encryption configurations:** migrate them (Classic `diskencryptionconfigurations`) or map them by name, so a policy that applies one can be copied. Today such a policy is Blocked.
