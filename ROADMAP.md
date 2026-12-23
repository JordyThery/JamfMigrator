# Jamf Migrator: roadmap

Ideas for later releases. Nothing here is decided until Jordy picks it.

## From the code review of 2026-12-23

- **Enrollment customization panes:** copy the single sign-on, LDAP and text panes (`pro/v1/enrollment-customization/{id}/all|sso|ldap|text`) with the customization, and its branding image. Today only the customization itself is copied, with a warning.
- **Custom privilege sets of Jamf Pro user accounts:** the Jamf Pro API has no privilege list; read and write it over the Classic API (`accounts/userid`) so a Custom account arrives with its privileges. Today it is copied with a warning.
- **Disk encryption configurations:** migrate them (Classic `diskencryptionconfigurations`) or map them by name, so a policy that applies one can be copied. Today such a policy is Blocked.
