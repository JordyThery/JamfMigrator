# Jamf Migrator: roadmap

Ideas for later releases. Nothing here is decided until the owner picks it.

## Design ideas from the design review of 2026-12-23

- **Ask before dropping a Preview:** switching mode or tenant drops the Preview and the objects unchecked by hand without asking. Ask "Discard Preview?" only when something was changed by hand or a run can resume. The tenant pickers are JTKit's, so this needs a JTKit hook first.
- **Clone Tenant and Wipe Tenant in their own window:** they are long multi-step sheets. For now they stay sheets; later perhaps an object list in the Preview step.
- **Step names in the sidebar:** the headings say "Step 1" to "Step 13"; add a short name to each ("Step 2 · Organization").
- **Say once why Run is off:** the reason shows at the top of the object list and in the bottom bar. Drop the bottom bar (its UI test `run-blocked-bottom` changes with it).
- **Shorter Guided Tour cards:** trim each card to one or two sentences.

## Design ideas from the design review of 2026-12-31

- **Long tenant names in the sidebar:** the source and destination names are shortened until they look almost the same. Show more of each name, for example on a second line, or the full name in a tooltip.
- **The counts line above the object list:** it is cut off at the default width. Let it wrap, or give it a tooltip with the full text.

## From the code review of 2026-12-23

- **Enrollment customization panes:** copy the single sign-on, LDAP and text panes (`pro/v1/enrollment-customization/{id}/all|sso|ldap|text`) with the customization, and its branding image. Today only the customization itself is copied, with a warning.
- **Custom privilege sets of Jamf Pro user accounts:** the Jamf Pro API has no privilege list; read and write it over the Classic API (`accounts/userid`) so a Custom account arrives with its privileges. Today it is copied with a warning.
- **Disk encryption configurations:** migrate them (Classic `diskencryptionconfigurations`) or map them by name, so a policy that applies one can be copied. Today such a policy is Blocked.

## From the live checks of 2026-12-31

What Jamf Pro 11.35.0 does with an update that leaves a password out is in [WATCHLIST.md](WATCHLIST.md). Until one of these is picked, the app keeps blocking these updates.

- **LDAP servers and directory bindings:** update without the password when the account name stays the same, as Jamf then keeps the stored one. Keep the block when the account name changes.
- **Policies with a local account:** leave the `accounts` list out of the update when the accounts are the same on both tenants, as Jamf then keeps the account and its password. Never send an account without its password: Jamf refuses the update but clears the stored password. Keep the block when the accounts differ.
- **Distribution points:** update with a `PATCH` (`application/merge-patch+json`) without the passwords instead of a `PUT`, as Jamf then keeps all four. Keep the block when a user name changes.
