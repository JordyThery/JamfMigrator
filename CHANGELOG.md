# Changelog

## Unreleased

- When Jamf refuses the sign-in, the message now says plainly that the client ID and secret, or the username and password, aren’t accepted.
- Preview and the run report say that an enrollment customization’s panes and branding image aren’t copied, and the source’s image address is no longer written to the destination. An update keeps the image set on the destination.
- A policy that applies a disk encryption configuration is held back with the reason, instead of pointing at another configuration on the destination.
- A Jamf Pro user account that signs in through LDAP keeps its LDAP server on the destination (matched by name; held back when the server isn’t there). An account with Custom privileges is copied with a warning to set its privileges on the destination.
- A distribution point keeps its backup distribution point on the destination, and an update that could clear its passwords is held back with the reason.
- The SMTP server settings are sent in the format Jamf Pro’s API documents.
- Mobile device PreStages with a list of device names no longer show as changed after every run.
- A patch management title whose site isn’t on the destination now says so.
- Blueprints and Compliance Benchmarks scoped to a device group now go to the group of the same kind on the destination when a computer group and a mobile device group share a name. When the destination has two groups of one kind with that name, the Blueprint or Benchmark is held back with the reason.
- When the destination refuses a Self Service icon, the run report names the privileges that allow the upload; any one of them is enough.
- Wipe Tenant’s Confirm step shows whether the typed name matches and what is still to do before Delete turns on. Clone Tenant’s Preview step says why Continue is off.
- Clone Tenant and Wipe Tenant say when the run report couldn’t be saved, and Wipe Tenant now offers Show Report in Finder at the end.
- Closing Clone Tenant or Wipe Tenant no longer shows the problem it was showing again in the main window.
- After a stopped run, Resume Run is the last and default button in the run window (Return chooses it; it still asks first).
- Open Secrets Settings… in Clone Tenant opens Settings on the Secrets tab.
- Review After the Run lists each object with its type.
- The View menu has Show Sidebar / Hide Sidebar (⌃⌘S).
- The delete mode banner is a darker red, so its text is easier to read in light and dark appearance.
- In the inspector, long reasons and warnings above the differences scroll instead of being cut off, and the main window is tall enough for the Clone Tenant and Wipe Tenant sheets.
- Object names that are cut short in the object list, the run log and the progress line show in full when you hover over them.
- VoiceOver: a Keychain problem in Settings › Secrets is announced, headings and Verify’s counts are read in words instead of symbols, the object list reads each name once, and Verify and Review After the Run rows are read as one item.

## 1.4.1 — 2026-12-18

- Updating an LDAP server, directory binding or PreStage with a manual Recovery Lock no longer replaces its password with a placeholder. The update waits until the password is set in Settings › Secrets. Policies that set a local account password are no longer updated.
- Delete mode and Wipe Tenant never run a plan that would leave the tenant without an administrator account. Accounts that get their access from an administrator group are kept.
- Mobile device PreStages keep their building and department.
- A Blueprint deployed on the source is deployed again on the destination when needed, and its division is no longer copied.
- Objects whose details can’t be read show as not checked instead of unchanged.
- Quitting during a run asks first and saves the run report.
- Clearer Clone Tenant checks and Preview texts, a warning when single sign-on is already on at the destination, and backups that handle any object name.

## 1.4.0 — 2026-12-03

- Preview, Verify, Wipe Tenant’s backup and Clone Tenant’s connection check can be stopped with Stop (⌘.), next to their progress or at the bottom of the wizard. They only read, so stopping writes nothing to the tenants; Preview Again, Verify Again or a new backup starts over. A stopped backup is removed, so Wipe Tenant still asks for a complete one.
- Clone Tenant and Wipe Tenant can be closed while they read; closing stops the reading. Close stays off only while a run writes.
- After a run that carried out its whole plan, the window says “Run Finished” with the counts, instead of “No Preview Yet”. Show Results, or Migration › Show Last Run Results, opens the run’s results again, and Preview Again plans the next run.
- When Run is off, the reason now also shows at the top of the object list, next to the objects it is about.
- The toolbar keeps the Copy/Delete switch apart from the actions, with Run last.
- The diff column keeps a minimum width, and the window can’t be made too narrow for all three columns.

## 1.3.1 — 2026-12-03

- Requests to Jamf identify Jamf Migrator by name and version, as Jamf recommends.

## 1.3.0 — 2026-11-30

- A Preview that couldn’t read a type or a tenant now says so, names the types and offers Preview Again, instead of saying there is nothing to do. Clone Tenant doesn’t move on from such a Preview, and the sidebar names a tenant that didn’t answer.
- Checking and unchecking objects and object types can be undone with Edit › Undo (⌘Z), for the current Preview. A new Preview starts afresh.
- The Migration menu has Check All and Uncheck All for the object types and for the objects of the type on screen; the toolbar’s Select menu names the type.
- Clone Tenant reopens on the step it was closed on while its plan is loaded, lists each object that wasn’t written with Jamf’s reason, has Verify Again when Verify finds differences, and keeps its buttons in reach on every step.
- The run window opens with how the run ended, and Resume Run stands out when there is something left to do. Objects a run didn’t finish are listed as “Not Written” (“Not Deleted” in delete mode) in the run window, Clone Tenant and Wipe Tenant.
- A run journal or payload export that can’t be saved is shown with the run’s results and noted in its report.
- Verify and Backup show their progress per type, like Preview.
- Alerts name the problem and offer the next step, such as Preview Again or Open Settings.
- The object list’s filter appears only on a type’s objects, names the type, clears when you pick another type, and says when nothing matches. A type that wasn’t part of the Preview says so, with a Preview button.
- VoiceOver announces when Preview, Run, the connection check, Backup and Verify finish, and each step of Clone Tenant; counts are read as words. The sidebar’s Check All and Uncheck All are easier to click.
- Choosing username and password for a new Jamf Pro tenant in Settings › Connections no longer switches back to API client.

## 1.2.3 — 2026-11-28

- A stopped run now shows as stopped, with how far it got, and Resume Run carries on where it left off, in the run window, Clone Tenant and Wipe Tenant alike.
- LDAP and directory binding passwords containing `$` or `\` are now written to the destination exactly as entered in Settings › Secrets.
- Wipe Tenant only accepts a backup made for the current Preview; a new Preview or a change of the selected types asks for a new backup.
- Backups and exports keep scripts and other object text as they are; only passwords and other secret fields, configuration profile passwords and license serial numbers included, are replaced by `<redacted>`.
- Copying no longer changes the destination accounts that keep it reachable: the account the destination signs in with and its full-access administrators are shown as Blocked, with the reason.
- Delete mode checks each Jamf Pro account again right before deleting it: if one became a full-access administrator since Preview, the run stops before deleting it and asks for a new Preview.
- A delete run that ends early lists the objects Jamf Pro refused and why, and an object still refused after every retry keeps Jamf Pro’s own reason.
- Run stays off after a tenant’s connection is edited in Settings until a new Preview. Jamf Migrator now has a single main window; Run, Clone Tenant and Wipe Tenant in the menu bar bring it back when it’s closed.
- Clone Tenant says when the ADE instances or distribution points couldn’t be read, with Load Again, instead of showing an empty tenant, and its connection check always matches the tenants shown.
- A Self Service icon whose file name contains quotes or line breaks now copies correctly.
- Jamf Migrator no longer asks for access to the Downloads folder.
- Settings › Export names the folder exports go to, also in Demo Mode, and the saved Verify report uses plain labels.

## 1.2.2 — 2026-11-23
- Policies with Fix Disk Permissions turned on now show a warning when copied
  to Jamf Pro 11.34 or later, which no longer keeps this setting.
- Policies with Fix Disk Permissions turned off no longer show as different
  after copying.
- Preview is more reliable when its checks run at the same time.

## 1.2.1 — 2026-11-16
- Preview and Verify no longer report a policy or macOS profile as different
  only because Jamf Pro left out its Self Service notification settings while
  notifications are off.
- The warning about Self Service notification settings that Jamf Pro doesn’t
  keep now also covers Jamf Pro 11.35.
- When the Keychain refuses to remove a tenant’s password, Settings keeps the
  tenant in the list and says so, so you can delete it again.

## 1.2.0 — 2026-11-02
- Settings asks to save or discard unsaved tenant changes, the Protected
  switch included, before it closes or another tab opens.
- Clone Tenant: Continue and Preview wait until the ADE instance and
  distribution point mappings have loaded; every step has a Back button, and
  after a run stops because something changed, Preview Again leads straight
  back to Preview. Changing a mapping after Preview turns Run off until the
  next Preview, and when Run or Verify can’t start, the wizard says why.
- A field Preview treats as unchanged (an empty value, or the same number
  written differently) no longer stops a run as “changed since Preview”.
- Stop shows “Stopping after the current object…” and ends a wait before a
  retry or a Blueprint deployment watch at once, also one that begins while
  the run stops; the object being written still finishes. The run view
  shows when Jamf asks the app to wait.
- Onboarding: a list the API client can’t read (policies, profiles, Mac apps
  or App Installers) only blocks the onboarding items that need it.
- Wipe Tenant’s backup covers the types Preview planned, so a tenant that
  connects directly to Jamf Pro is no longer refused because of Blueprints
  and Compliance Benchmarks.
- A Keychain that can’t be read is reported as such, instead of as a
  missing client secret, password or Settings › Secrets value.
- A server address saved without https:// gets it added; an http:// address
  asks for https.
- The object list shows each type’s counts and how many changes are checked,
  and the sidebar’s counts are in words; the inspector’s differences can be
  sorted by field, source or destination, and a missing value reads “Not set”.
- Opening Settings › Secrets no longer saves the stored passwords again.
- Self Service icons are copied also when their address redirects to another
  secure (https) address.
- Jamf Pro 11.34 doesn’t keep the Self Service notification settings of
  policies and macOS profiles: when a copied policy or profile has Self
  Service notifications turned on, Preview and the run report say so for an
  11.34 server, so you can set them in Jamf Pro after copying.
- The app follows the Mac’s Light or Dark appearance; Settings no longer has
  an Appearance choice or a General tab.
- The delete-mode banner names the tenant and has a Switch to Copy button;
  the wizards’ Close button is at the bottom.
- Clearer badges and status lines for VoiceOver and in high contrast.

## 1.1.0 — 2026-10-31
- Fixed: a Blueprint that isn’t deployed on the source was deployed on the
  destination, and an out-of-date one wasn’t deployed. Now only a deployed
  Blueprint is deployed, and an out-of-date one is deployed with a warning.
- Fixed: a run could skip objects a new Preview planned, and report them as
  done, when an earlier run of the same tenants had stopped or failed. Only
  Resume Run of the same Preview skips what was already done.
- Settings › Secrets values no longer appear in saved payloads (Settings ›
  Export) or in the inspector’s differences: passwords, password hashes,
  Secrets values and license serial numbers show as “<redacted>”.
- Delete mode and Wipe Tenant never remove the account a direct connection
  signs in with, nor a Jamf Pro account or group with full access and the
  Administrator privilege set; Preview lists them as kept.
- Clone Tenant’s Run and Resume Run now ask for the same confirmation as the
  toolbar’s Run, with the tenant name and counts.
- While a run is writing, the tenants and the Copy/Delete mode can’t be
  changed.
- Stop lets the object being written finish, so the report says what
  happened to it.
- Fixed: App Installer deployments lost their category and site.
- A Compliance Benchmark Replace that can’t delete or recreate the benchmark
  is reported as failed, and says when the benchmark was already deleted; a
  patch title whose settings couldn’t be written after subscribing says so.
- Onboarding items are matched by name on the destination (Preview blocks the
  setting when one isn’t there); single sign-on that is off on the
  destination stays off.
- Blueprints and Compliance Benchmarks can use device groups the same run
  creates.
- A list Jamf answers without its contents is an error, never an empty tenant.
- Wipe Tenant’s delete button stays off when Run can’t run, and the finished
  count shows only the objects actually deleted.
- Editing a tenant’s server, region or Environment ID clears the plan.
- Clearer, consistent wording throughout (Check All, Clone Tenant, counts with
  the right plural).
- Run now carries out exactly the plan Preview showed: only the checked
  objects that Preview marked to create, update or delete. Unchanged
  objects are skipped, objects added after Preview are left alone, and
  changing the selected types after Preview turns Run off until you
  preview again.
- Run stops before writing an object that changed on the source or the
  destination since Preview, or when Settings › Secrets or the mappings
  changed, and asks for a new Preview. The run report says what changed
  (for Secrets only that they changed, never a value).
- Objects with the same name on the source are all blocked, as are
  duplicates on the destination; Run never picks one of them.
- Unchecking an object that a checked object needs (for example a script’s
  new category) turns Run off and says which object needs it.
- If creating an object fails during Run, the objects that need it are not
  written with a missing reference; they are reported as not written, and
  Resume Run retries them.
- Delete mode deletes only the objects Preview listed, and stops if one
  changed since Preview.
- Verify marks a type it couldn’t read as “Not checked” instead of
  passing it.
- Fixed: new static computer groups failed to copy (Jamf answered with
  an error); they are now created empty as intended.
- Blueprints and Compliance Benchmarks are left out of Preview while a
  tenant connects directly to Jamf Pro, instead of showing as blocked.
- The run window's help names where run reports are saved, also in demo
  mode.

## 1.0.5 — 2026-10-22
- Fixed: patch management titles were never copied — the type always
  appeared empty, and patch policies were blocked as a result. Titles are
  now listed, created by subscribing the destination to the same title
  from the same patch source, and updated with the source's display name,
  category, site, notifications, packages and accepted extension
  attributes.
- The Permissions page notes the patch source reads a new title needs on
  the destination.

## 1.0.4 — 2026-10-22
- Licensed software is now copied (step 7). The licenses and their
  purchasing details are copied; the list of matching computers comes
  from inventory and is not, and license attachments are left behind with
  a warning in the run report.
- The Permissions page lists the new type, and notes Jamf Pro's separate
  View License Serial Numbers privilege for direct connections.

## 1.0.3 — 2026-10-15
- An update check: at launch, at most once a day, the app asks GitHub
  for the latest release and offers a newer one with its release notes
  and a download. Check on demand from Jamf Migrator › Check for
  Updates…; turn the daily check off in Settings › Updates.

## 1.0.2 — 2026-10-15
- A dry run now shows a clear progress view while it plans (“type 12 of
  51”), and opens on a new Summary page: totals per outcome, every
  planned type with its counts, and a legend for the sidebar badges.
- Clone Tenant: missing permissions and a non-empty destination are
  warnings now and no longer block the wizard (“Continue Anyway”), with a
  button to leave the denied types out. Blueprints and Compliance
  Benchmarks are skipped on direct connections instead of being reported
  as missing permissions.

## 1.0.1 — 2026-10-05
- Fixed: secrets and passwords entered in Settings were not saved in the
  released build, so every tenant failed with “No client secret or
  password is stored”. Secrets now go to the login keychain, and Settings
  shows a warning if the Keychain ever refuses a save.

## 1.0 — 2026-10-04
First release. A complete rewrite of Replicator as a SwiftUI app for
macOS 26: 52 object types over the Jamf Platform API gateway or direct
Jamf Pro connections, a dry-run preview with field-level diffs,
selective migration down to a single object, a resumable journaled
engine, the Clone Tenant and Wipe Tenant guided flows, a verify pass,
and a guided tour.
