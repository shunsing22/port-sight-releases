# Port-Sight Admin Guide

This guide is for the people who install, run and secure Port-Sight: whoever holds an admin account in the application and, usually, a shell on the server it runs on. It covers what only an administrator can see or change: installation housekeeping, accounts and sign-in, switches and their SNMP settings, polling, tags, the settings behind every report and map, availability, outages, the assistant, email, the System pages, the licence, the audit log, and security.

Day-to-day use of Port-Sight (the dashboard, reports, maps, Find Host, Top Talkers and the rest) is described in the **Port-Sight User Guide**, and this guide points to it by chapter title wherever the everyday side lives. Installing Port-Sight in the first place, enabling HTTPS and disaster recovery are described step by step in the **Deployment Guide**, and fixes for specific symptoms are in the **Troubleshooting Guide**. Admin pages are under **Admin** in the sidebar, in four groups: **Network** (Switch Management, Archived Switches, Polling, End of Life, Catalyst Center, Flow Collector), **Organize** (Tags, Tag Rules, Asset Registry), **Access** (User Management, LDAP / AD, SAML SSO, Audit Log) and **System** (Settings, Backups, Health & Updates, License, Help). Press **Ctrl+K** anywhere and type a page's name to jump to it.

---

## Admin guide contents

- [1. Installing and updating](#1-installing-and-updating)
- [2. Users and access](#2-users-and-access)
- [3. Switch management](#3-switch-management)
- [4. Polling](#4-polling)
- [5. Tags and tag rules](#5-tags-and-tag-rules)
- [6. Reports and saved reports](#6-reports-and-saved-reports)
- [7. Network maps, NetFlow and link events](#7-network-maps-netflow-and-link-events)
- [8. Availability](#8-availability)
- [9. Outages](#9-outages)
- [10. The assistant](#10-the-assistant)
- [11. Email](#11-email)
- [12. System](#12-system)
- [13. Licence](#13-licence)
- [14. Audit log](#14-audit-log)
- [15. Asset registry and end-of-life](#15-asset-registry-and-end-of-life)
- [16. Security notes](#16-security-notes)
- [Glossary of admin terms](#glossary-of-admin-terms)

---

## 1. Installing and updating

The deployment guide is the reference for getting Port-Sight onto a server: the one-line installer, manual installation on each platform, the `.env` settings, HTTPS, and disaster recovery. This chapter covers what you do with an installation once it exists: which channel it follows, how it updates, the daily housekeeping job, backups and restores, the encryption key, and the support archive command.

### 1.1 The installation folder

Everything an installation needs lives in one folder: `/opt/port-sight` from the Linux and macOS installer (`/opt/port-sight-beta` for a beta installation), `C:\Port-Sight` from the Windows installer, or wherever you chose. It holds:

- `docker-compose.yml`, which names the four containers: the web front end, the backend, the PostgreSQL database and the flow collector.
- `.env`, the installation's settings and secrets. The installer generates it with random secrets. On Linux and macOS it is readable only by its owner (mode 600): the installer, `update.sh` and the daily maintenance job set that every time they run. From 2.20.5 the Windows installer and `update.ps1` also restrict `.env` to the current user; if Windows refuses, the script prints an `icacls` command to run by hand.
- `certs/`, where `cert.pem` and `key.pem` go when you enable HTTPS.
- `update.sh` and `maintenance.sh` (`update.ps1` on Windows).

The settings in `.env` you are most likely to touch are `HTTP_PORT`, `CORS_ORIGINS` (every address users type to reach Port-Sight), `ACCESS_TOKEN_EXPIRE_MINUTES` (section 2.4), `STRIP_SWITCH_DOMAIN` (show `sw1` instead of `sw1.example.com`), `FLOW_PORT` (section 7.5) and `PORT_SIGHT_VERSION` (section 1.4). If Port-Sight sits behind your own reverse proxy, also set `TRUSTED_PROXY_CIDRS` (section 2.8). The deployment guide's "Configuration Reference" describes each one.

After editing `.env`, apply it with `docker compose up -d` from the installation folder. `docker compose restart` does **not** re-read `.env`; a restarted container keeps the values it was created with.

### 1.2 Stable and beta channels

An installation follows one of two channels:

- **Stable** (the default) runs released versions. The images are tagged with the version number and `latest`.
- **Beta** runs pre-release builds that carry new features before they reach stable. Beta builds are tested, but not as long; use them on a test server or beside production, not instead of it.

The beta installer (`install-beta.sh`) creates a separate installation in `/opt/port-sight-beta` with its own database, its own backups volume, web ports 8080 and 8443, and flow collector port 2056, so it can run on the same host as production without touching it. `update.sh` works out the channel by itself (from the compose file, or from a `PORT_SIGHT_VERSION` that contains `beta`) and refreshes itself from that channel before it does anything else.

The update check (section 12.3) follows the installation's channel: a stable installation is told about stable releases only.

### 1.3 Updating

From the installation folder:

```bash
./update.sh          # Windows / Docker Desktop: .\update.ps1
```

The updater:

1. Refreshes itself from your channel, then runs the new copy.
2. Adds the flow collector service to an older compose file if it is missing (it backs the file up first).
3. Pulls the current images, recreates the containers, and checks that the flow collector is on the right network and port.
4. Clears the kernel's stale UDP tracking entry for the flow collector port when the `conntrack` tool is installed (section 7.5).
5. Runs the maintenance job once (section 1.5), which removes the Port-Sight image versions you no longer use, and installs the daily job if it is missing.
6. Prints the running version.

Removing old images matters. Docker keeps every version you have ever pulled, about half a gigabyte per release, and a full disk stops PostgreSQL cold: the database container goes unhealthy and the stack stops with `dependency db failed to start`. Only Port-Sight's own unused images are removed; data volumes and other applications' images are never touched.

Your data and settings survive an update. Database changes that a new version needs are applied automatically when the backend starts. An update restarts every container, so the web interface is unavailable for a minute, any SSH terminal session closes, and a backup or restore that is running at that moment is discarded rather than resumed.

**Switch tags that differ only in letter case (2.20.5).** Before 2.20.5 an installation holding both `Maintenance` and `maintenance` (or both forms of `non-production`) as switch tags could not start: the step that adopts the built-in tag ran into the other one on every start. From 2.20.5 the two are merged first: the tag with more assignments is kept, every assignment, suppression, tag rule and VLAN site name of the other moves to it (a manual assignment stays manual), the other is deleted, and the backend log gets one line, for example `migration 0710: merged duplicate switch tag(s) 'Maintenance' (id 12, 3 assignments moved) into 'maintenance' (id 4)`. There is nothing for you to do.

**The first update to 2.20.2 changes your `docker-compose.yml`.** The updater never downloads a new compose file, so on Linux and macOS `update.sh` adds two things to the one in your installation folder (it also sets `.env` to mode 600, section 1.1):

- Settings for the web container: `HTTPS_PORT`, `TRUSTED_PROXY_CIDRS` and `HSTS_MAX_AGE`. They read their values from `.env`. With nothing set there, the visible changes are that the HTTP-to-HTTPS redirect now keeps your HTTPS port and that browsers are told to remember HTTPS (section 16.5 and the deployment guide's "Reverse Proxy and HTTPS").
- A cap on container logs: 20 MB per file and 5 files per container. Without a cap Docker keeps every log line for ever, on the same disk as the database. A service that already sets its own `logging:` keeps it, and a file that already has an `x-logging:` block is left as it is.

Before it changes anything the updater saves a dated copy next to the file (`docker-compose.yml.bak-YYYYMMDD`). It then checks the result with `docker compose config`; if the new file would not validate, it puts the old one back, prints a warning and carries on with the update. A compose file with Windows line endings is not changed, and the updater says so: convert it to Unix line endings and run `./update.sh` again, or add the lines by hand. If the web container's `environment:` is written on one line, the updater tells you to add the three settings yourself. From 2.20.5 `update.ps1` makes the same two changes (before that it did not); an installation made with a 2.20.2 or later installer already has them.

The long form, if you prefer to run the steps yourself:

```bash
docker compose pull && docker compose up -d && ./maintenance.sh run
```

### 1.4 Pinning a version

To stay on one version, set it in `.env`:

```bash
PORT_SIGHT_VERSION=X.Y.Z
```

with the version you want in place of `X.Y.Z` (the Updates tab shows the running one), then run `docker compose up -d` (or `./update.sh`). The update check still tells you when a newer version exists, but nothing changes until you edit the value. Remove the line, or set it to `latest`, to follow the stable channel again. A specific beta can be pinned the same way.

The maintenance job keeps the pinned image and removes the others.

### 1.5 The daily maintenance job

On Linux the installer and every `./update.sh` install a daily cron job, one per installation (`/etc/cron.d/port-sight-maintenance-<folder>`), that runs at 03:17 and logs to `/var/log/port-sight-maintenance.log`. Each run:

- removes Port-Sight image versions other than the one in use, and Docker's untagged leftovers;
- compacts the kernel's free memory (long uptimes plus large deletes can leave the kernel unable to give Docker the memory a new container needs);
- hands the host's network, route, gateway, clock-source and time-sync facts to the backend, so a support bundle made from the web interface carries the host's state (section 12.5);
- deletes support archives older than 14 days that `collect-logs` left in the installation folder, and nothing else;
- logs the free disk space.

Installing the job needs root. If the installer could not (no `sudo`), run once:

```bash
sudo ./maintenance.sh install-cron "$PWD"
```

`sudo ./maintenance.sh remove-cron` removes it. Docker Desktop on Windows and macOS has no cron; there the updater does the image cleanup each time you update.

### 1.6 Backups

**Admin > System > Backups** makes compressed copies of the whole database. A backup is a `.sql.gz` file named with the date and time, with the Port-Sight version written into its first line. It contains everything Port-Sight stores in the database: switches, interfaces and their history, poll results, tags and rules, maps and the images uploaded to them, availability history, outages and their attachments, users, settings and the licence.

A backup does **not** contain:

- the `.env` file, and with it the encryption key (section 1.8);
- the HTTPS certificate and key in `certs/`;
- anything held only in memory, such as the flow collector's 15-minute window.

Keep a copy of `.env` and `certs/` somewhere safe, apart from the server.

Map images are stored in the database from 2.20.2 on, so they are in every backup and survive updates. Before that they were kept in a folder outside any Docker volume: every update deleted them and a backup never held them. An image uploaded before 2.20.2 may show **Missing: upload again** in the map editor's asset list; upload the same file again and every map that uses it shows it again (section 7.1). A backup also leaves out the assistant's read-only data views (section 10.2): Port-Sight rebuilds them at every start and after every restore.

**Creating a backup.** **Create Backup** starts a background job and the page shows its progress ("850 MB written"). The dump streams straight to disk, so a database of several gigabytes takes minutes rather than timing out; reloading the page while it runs picks the progress up again. Only one backup or restore runs at a time.

**The schedule card.** Off by default. Turn on **Run backups on a schedule** and choose daily, weekly (a day of the week) or monthly (a day from 1 to 28) and a time. The time is in the display timezone. When first switched on it is weekly, Sunday, 03:00. A scheduled run is the same job as the button; if a backup or restore is already running when it fires, the scheduled run is skipped and logged rather than queued.

- **Keep newest** (1 to 100, default 10) applies to manual and scheduled backups together: after each successful backup the oldest files beyond the limit are deleted.
- **Warn when stale after** (default 30 days; 0 turns it off) works whether or not the schedule is on. When the newest backup is older than this, or there has never been one, administrators see a banner on every page and the Health tab marks the backup as stale. The banner can be dismissed for the session and returns until a fresh backup exists.

**Getting backups off the server.** Backups are stored on a Docker volume on the same host, which does not survive the loss of that host. Either download them (each row's **Download**), or push them to another server over SFTP:

- The **SFTP Push** card takes a host, port (22), username, a password or a pasted private key, and a remote directory. The password or key is stored encrypted and never shown again; the page shows only that one is set.
- **Push every backup over SFTP** pushes each backup right after it succeeds. Each row also has **Push now**, and shows whether the last push worked, failed (with the reason), or never happened.
- **Test Connection** checks the settings. The first successful connection pins the remote server's SSH host key. If that key later changes (a rebuilt backup server), every push is refused until you click **Reset Host Key** to confirm the change was expected.

The **Test Connection** button tests the settings as they are saved, not what is typed in the form. While the form differs from what is saved, the button is disabled and the line "The test uses the saved settings, so save first." appears beside it: save, then test.

Scheduled runs, pushes, connection tests and host key resets are all recorded in the audit log.

A backup row's **Delete** asks first. The **Delete Backup** box names the file, its size and its date and says it cannot be undone; nothing is deleted until you confirm with **Delete**.

### 1.7 Restoring a backup

**Restore from File** replaces **all** current data with the contents of a `.sql.gz` backup file. The page asks you to confirm before it lets you choose the file. The restore runs as a background job with live progress, and other database connections are closed while it runs. The largest file accepted is 1 GB compressed (the web server accepts up to 1.1 GB, so a file under the limit is never cut off on the way in). The uploaded file is removed afterwards and is not added to the backup list.

**A restore is all or nothing.** It runs as one database transaction and stops at the first error. If anything fails, the database is left exactly as it was and the page says so: "Restore failed and was rolled back; the database is unchanged." followed by the database's reason.

**The file is checked before anything is changed.** Port-Sight reads the whole file first and refuses it, leaving the database alone, when it is not a valid gzip archive ("File is not a valid gzip archive"), when it stops part-way ("The backup file ends inside a quoted string, a comment or COPY data: it is cut short."), or when it contains psql client commands, which a Port-Sight backup never holds ("The backup file is not a plain pg_dump file: line N holds a psql command (a backslash outside any quoted text). Port-Sight refuses files that carry psql commands."). The check is not a substitute for trust: a file is still SQL that runs with the application's database rights, so restore only files made by Port-Sight's Backups page or by `pg_dump`.

- Restoring needs a valid licence or an active trial. With an expired licence the button is disabled.
- **A backup from an older version** restores into a newer installation. Port-Sight brings the database up to date by itself right after the restore, with no restart: the new tables, columns and the assistant's data views are created. If that last step fails, the page says "Database restored, but bringing it up to this version failed (...). Restart the backend now." and a restart finishes the job.
- **A backup from a newer version** than the one running is restored, but the page warns you: "Restore succeeded, but the backup was created on vX.Y.Z, a newer version than this instance. Upgrade Port-Sight to that version, then restart the backend." Do that before you rely on the data; the older program may not understand a newer database.
- After a restore, sign in again: the users, passwords and settings are the backup's.

To move Port-Sight to a new server, or rebuild after losing one, follow the deployment guide's "Disaster recovery" procedure. The short version: install fresh, copy the old `.env` (at least `CREDENTIAL_ENCRYPTION_KEY` and `SECRET_KEY`) into place before starting the stack, start it with `docker compose up -d`, then restore the backup and poll one switch to prove it.

### 1.8 The encryption key

`CREDENTIAL_ENCRYPTION_KEY` in `.env` encrypts every secret Port-Sight stores in the database: SNMP community strings and SNMPv3 passwords, the LDAP bind password, the SAML service provider key, the mail server password, the SFTP password or key, the Catalyst Center service account password and the assistant's API key. The installer generates a new random key for every installation.

- **Never change it on a running installation.** The secrets already stored cannot be read with a different key.
- **A backup does not carry it.** Restoring onto a server with a different key brings every row back, but every poll fails because the SNMP credentials cannot be decrypted: Poll History shows "Config error: the stored SNMP credentials of this switch cannot be decrypted with this server's CREDENTIAL_ENCRYPTION_KEY. ..." and the rest of the sentence says to restore the original key or enter the credentials again. This is a fault of the installation, not an outage: the heartbeat and the poll record no observation for those switches, so the availability report does not show them (or the fleet) as down, and the backend logs one line per heartbeat pass saying how many switches were skipped. Copy the old key into the new server's `.env` and run `docker compose up -d --force-recreate backend`; check it with `docker compose exec backend env | grep CREDENTIAL_ENCRYPTION_KEY`.
- **If the old key is lost**, restore anyway: everything else comes back. Then re-enter the SNMP credentials (the bulk **Edit selected** dialog in section 3.4 does many switches at once) and the other secrets listed above; they are encrypted again with the new key.

`SECRET_KEY` signs sign-in tokens. Changing it signs everybody out; nothing else is lost.

### 1.9 The support archive command

When the web interface is unreachable, collect what support needs over SSH, from the installation folder:

```bash
./maintenance.sh collect-logs                       # writes one archive and prints its path
./maintenance.sh collect-logs --send                # ...and emails it to support
./maintenance.sh collect-logs --send --reply-to you@example.com
./maintenance.sh collect-logs --out /tmp/ps.zip --lines 5000
```

It needs only Docker, not a working Port-Sight. It collects the host's facts (disk, memory, Docker versions, hypervisor, interfaces, routes, gateway reachability, clock source, time sync, IP forwarding, Docker's NAT rules) and the last 2,000 lines of each container's log, and, when the backend is running, asks it to add the application's own bundle. The result is one zip file.

- **`--send`** emails it to support through the mail settings (chapter 11), copying `--reply-to` or, failing that, the first administrator with an email address. The mail body carries the diagnosis findings, so support reads the likely cause first. When it cannot send, it prints how to copy the file off the server instead.
- **It never contains** `.env` values (only the setting names), passwords, SNMP credentials, API keys or tokens.
- When the backend added its bundle it also keeps a copy, so the archive appears under **Admin > System > Support archives** (section 12.5) and can be sent from there once the interface works again.
- The copy left in the installation folder is deleted by the daily job after 14 days.

The deployment guide's "Collecting a support archive from the command line" shows the exact output.

### 1.10 A first-week checklist

After a new installation, in this order:

1. Complete the setup page to create the first admin account (section 2.2), then create a second admin so you can never be locked out.
2. Set the **Display Timezone** on the General tab of Settings, and check the server's clock (section 12.4).
3. Enable HTTPS (deployment guide, "Enabling HTTPS") and add every address users type to `CORS_ORIGINS`.
4. Copy `.env` somewhere safe, away from the server (section 1.8).
5. Turn on the backup schedule and, ideally, SFTP push (section 1.6).
6. Add the three switch lines (section 3.1) to your switch baseline, then add switches (section 3.3) and run **Poll All Now**.
7. Create a few site tags (section 5.1) and the tag rules your reports need (section 5.3).
8. Set the interface poll schedule (section 4.2), remembering it runs in the display timezone.
9. Activate your licence before the trial ends (chapter 13).
10. Connect LDAP or SAML if your organisation signs in that way (chapter 2), and configure mail (chapter 11) so the availability report and support archives can be sent.

---

## 2. Users and access

Port-Sight accounts come from three places: local accounts you create, LDAP or Active Directory, and SAML single sign-on. All three share one user list on **Admin > Access > User Management**, where each user carries a badge for where the account came from.

### 2.1 Roles

There are two roles, **admin** and **user**. There is no read-only or viewer role.

- **Users** can read every report, map and dashboard, see end-of-life dates and badges (only admins edit them), use Find Host, write interface notes, save their own Report Builder reports, keep their own Capacity Trends boards, and use the assistant if it has been opened to all users. They can log outages only when the outage write role allows it (chapter 9).
- **Admins** can do all of that, plus everything under **Admin** in the sidebar: switches, polling, tags and tag rules, map editing, maintenance windows, settings, users, backups, the licence and the audit log. Admin-only actions inside shared pages (the E911 tab, acknowledging link events, marking maintenance, deleting an outage) are hidden from users and refused by the server if attempted.

Non-admins do not see the Admin section of the sidebar at all, and the command palette (Ctrl+K) lists admin pages only for admins.

A user who reaches an administrator-only page anyway (by typing its address or following an old link) sees a short panel headed "This page is for administrators", with a link back to the dashboard, instead of a page full of failed requests. The server refuses the requests either way.

### 2.2 The first administrator

A new installation has no accounts. The first person to open it is sent to a one-time **setup** page that asks for an email address, a username and a password; that account becomes the first administrator. As soon as any account exists, setup is closed for good, and further accounts are created by an admin or arrive through LDAP or SAML.

Port-Sight will not let you lock yourself out: the **last active admin** cannot be demoted or deactivated ("Cannot demote or deactivate the last active admin"), and you cannot delete your own account or the last admin. Promote a second admin first.

### 2.3 Local accounts and passwords

To create a local account, click **Add User** on User Management and give an email address, a username, a password and, if wanted, admin rights. LDAP and SAML accounts are not created here; they appear automatically the first time the person signs in.

- **Password rule:** at least 12 characters. There is no complexity rule and no expiry.
- **Username rule:** up to 100 characters, no `@` and no spaces, and unique ignoring letter case (`Alice` and `alice` are one name; email addresses are unique ignoring case too). A name that breaks the rule is refused with "Username cannot contain @ or spaces", and a name already taken with "A user with that email or username already exists" (new account) or "Username already in use" (rename). The first-administrator setup page applies the same rule. The reason is that Port-Sight reads `name@domain` typed at sign-in as a directory sign-in. Accounts created before 2.20.2 with an `@` in the name keep working: when no directory accepts `name@domain`, Port-Sight tries the local account whose whole name is that text, so an administrator who was created that way can sign in again by typing the full name. Such an account can still be edited; only a changed name is checked against the rule.
- **Must change password** is ticked by default for a new account: at first sign-in the person is taken straight to the Change Password page and cannot go elsewhere until they have chosen their own.
- **Resetting a password** from User Management signs that person out everywhere: every session they had stops working, and they sign in with the new password. Tick **must change password** as well if you want them to choose their own afterwards.
- **Changing your own password** (the **Change Password** link at the bottom of the sidebar) keeps your current session and signs out your other sessions. It is offered for local accounts only; LDAP and SAML passwords belong to the directory or identity provider.
- **Deactivate or delete.** Deactivating stops the account at once, including any session it has open, and keeps the account for the record. Deleting removes it; the audit log keeps the username on the entries it wrote.

### 2.4 Sessions

A sign-in lasts a fixed time from the moment of signing in, then the person is sent back to the login page, returning to the page they were on. There is no idle timeout and no "remember me". The length is `ACCESS_TOKEN_EXPIRE_MINUTES` in `.env`: the installer writes **480** (8 hours). If the line is missing from `.env`, the compose file falls back to 60. Change it and run `docker compose up -d`.

**Sign-in protection.** Five failed sign-ins from one address within 15 minutes block further attempts from that address for 15 minutes ("Too many failed login attempts"), even with the right password. The count is per address, not per account, and a restart of the backend clears it. The address is the one the web container measured for the connection: a browser cannot change it by sending its own `X-Forwarded-For` header. Behind your own reverse proxy, see section 2.8. A failed sign-in is answered in the same time whether or not the username exists.

### 2.5 LDAP and Active Directory

**Admin > Access > LDAP / AD** connects Port-Sight to one or more directories. Each configuration has:

- **Display name**, and a **Domain suffix** such as `example.com`.
- **Priority** (lower is tried first) and an **Enabled** switch.
- **Server**: one domain controller, or several separated by commas, used as a pool. Port-Sight makes one pass over the list and skips a server that does not answer for the rest of that sign-in.
- **Port**: 389, or 636 when **Use TLS** is ticked. **Use TLS** means LDAPS; StartTLS is not offered. With TLS off the page warns that credentials cross the network in plain text.
- **Verify certificate** and a **CA certificate** box (paste the PEM text, or give a path on the server). Leave verification off only on a closed management network.
- **Bind DN** and **bind password**: a service account that can search the directory. The bind password is stored encrypted and never shown again; leave it blank when editing to keep the stored one.
- **Base DN**, **User filter** (default `(sAMAccountName={username})`), **Username attribute** (`sAMAccountName`) and **Email attribute** (`mail`).
- **Access group DN** and **Admin group DN**. A group name may contain parentheses, for example `CN=Net Admins (East),OU=Groups,DC=example,DC=com`.

How sign-in is routed:

- A username typed as `user@example.com` is tried only against the configuration with that suffix, and never falls back to a local account.
- A bare username is tried against each enabled configuration in priority order. A configuration where the user does not exist, or whose server cannot be reached, passes to the next; a wrong password stops at once. If no directory knows the name, a local account of that name can sign in. The same holds when no directory answers at all: local accounts, including the administrator you created at setup, still sign in. When every listed server of a directory is down, the attempt fails within seconds (before 2.20.2 a sign-in could hang for ever); a directory that accepts the connection and then stops answering is given up on after 30 seconds. Each directory that could not be reached is written to the audit log as `ldap_server_unreachable`, and a `name@domain` sign-in that no directory could answer shows "Directory service unavailable".

Groups decide who gets in and who is an admin:

- A user must be in the **access group** or the **admin group**. Admin group members are let in as admins.
- With neither group set, nobody can sign in through that configuration ("Not authorized for this application"). Set at least one.
- Nested groups count (Active Directory's in-chain matching is used).
- Admin rights for directory users are re-applied from the admin group at every sign-in. User Management shows "Managed by AD" instead of an admin checkbox for them, because a change made there would be overwritten at their next sign-in.
- **Email addresses.** A directory user's email comes from the **Email attribute**. If another account already has that address (often the same person's local account), the directory user still signs in and the address is simply not stored a second time. A directory user with no email at all can sign in, and can be edited and deactivated on User Management.

**Test** (on an existing configuration) runs four checks and reports each: the service account bind, a user search, whether the access and admin group DNs exist, and, if you type a sample username, that user's DN and the role they would get (admin, user, or no access). Run it after every change. The button is labelled **Test Connection** and tests the saved configuration, not the form. While the form differs from what is saved, the button is disabled and the line "The test uses the saved settings, so save first." appears under it: save, then test.

### 2.6 SAML single sign-on

**Admin > Access > SAML SSO** connects Port-Sight to an identity provider such as Entra ID, Okta or Shibboleth. The user guide's chapter 9 Single Sign-On with SAML walks through the setup for each, the value exchange with the provider, access modes and troubleshooting; this section adds what an administrator should know beyond it.

- **More than one provider** can be enabled. Each gets its own **Sign in with ...** button on the login page, in priority order. Users who sign in through SAML are created automatically the first time; you do not pre-create them.
- **Sign-in must start from Port-Sight's login page.** A tile in an identity provider's portal (an "apps" page) is refused as unsolicited, with "Start sign-in from the Port-Sight login page". This is replay protection, not a fault.
- **Access mode** is **Open** (anyone the provider authenticates) or **Group** (only members of the access group). An **Admin group** value can be set in either mode; when it is set, admin rights for that provider's users are re-applied at every sign-in and User Management shows "Managed by SSO". When it is blank, you grant admin by hand.
- **Signature requirement** defaults to **Either**: Port-Sight always requires a valid signature, on the response or on the assertion. Stricter modes exist if a policy demands one.
- Failed SAML sign-ins are recorded in the audit log as `saml_auth_failed` (signature, certificate or configuration) or `saml_access_denied` (authenticated but not in an allowed group). The latter lists the attribute names the provider actually sent, which is the quickest way to fix a group attribute name.
- Port-Sight does not need to be reachable from the internet for SAML; only the user's browser talks to both sides. There is no single logout.

### 2.7 What the login page shows

The login page always has the username and password boxes, which serve local and LDAP accounts alike, and one **Sign in with ...** button per enabled SAML provider. Nothing on the page names an LDAP domain; tell your users whether to type `name` or `name@example.com`.

### 2.8 When someone cannot sign in

- **"Too many failed login attempts"**: the address is blocked for 15 minutes after five failures (section 2.4). Wait, or restart the backend to clear it.
- **One person's lockout blocks everybody, or every audit log entry shows the same address.** Port-Sight sits behind your own reverse proxy or load balancer, so every connection reaches the web container from the proxy's address. Port-Sight ignores an `X-Forwarded-For` header sent by a browser (otherwise anyone could choose the address the lockout and the audit log use), so it has to be told which proxies to believe. Set `TRUSTED_PROXY_CIDRS` in `.env` to the proxy's address or range, for example `10.1.2.3,10.1.4.0/24`, and run `docker compose up -d`. `docker compose logs frontend` then shows `Trusting X-Forwarded-For from: ...`. List only proxies you run: a listed address is believed.
- **Directory sign-ins fail but local accounts work**: none of the directory servers answered. Look in the audit log for `ldap_server_unreachable`, then run **Test** (section 2.5). A `name@domain` sign-in shows "Directory service unavailable" while that lasts.
- **A local account whose username contains `@`** (allowed before 2.20.2): type the whole name, `@` included. Port-Sight tries the directories first and, when none accepts it, signs in the local account with that exact name.
- **A directory user is refused with correct credentials**: check that they are in the access or admin group, that at least one group DN is set, and that they typed the format the configuration expects (`name` or `name@example.com`). **Test** with their username shows the role they would get.
- **Every directory sign-in fails**: run **Test**. A failed service account bind means the bind DN or password is wrong or the account is locked; a server that cannot be reached means a firewall or a wrong port (389 or 636).
- **An SSO user arrives as a regular user when they should be an admin**: the admin group value does not match what the provider sends (a group name typed where the provider sends an object ID, for example). The audit log's `saml_access_denied` entries list what was received.
- **"Account disabled"** or **"Account deactivated"**: the account was deactivated on User Management.
- **The page will not load at all**: that is a server problem, not a sign-in problem; see the troubleshooting guide's "I can't access the web interface at all".

### 2.9 API keys for another system

**Admin > Access > API Keys** lets another system, an inventory system for example, read the list of devices Port-Sight polls. That system does not sign in. It presents a key.

**What a key can do.** A key reads the device list and nothing else. It cannot sign in, it cannot open any other page or route, and it cannot change anything. The list holds, for each switch: its name, management address, model, whether it is active, the time of its last successful poll and of its last hardware poll, and the serial numbers Port-Sight holds for it (chassis, stack members, modules, power supplies and fans). No SNMP setting and no credential is in it.

**Creating a key.**

1. Click **New key** and give it a label that names the system that will use it.
2. In **Allowed source addresses**, enter the address of the server that will call, or its range: one per line, IPv4 or IPv6, an address or a CIDR range. With a list, a request from any other address is refused even when the key is right, so a key that leaks is of no use elsewhere. With the box left empty, the key works from any address that can reach this server, and the table shows **Any address** as a warning.
3. Click **Create key**. The key is shown once. Copy it into the other system, then click **I have copied the key**.

Port-Sight stores a hash of the key, not the key, and cannot show it again. When a key is lost, delete it and create a new one.

**How the other system calls.** It sends the key in the header `X-API-Key`:

```bash
curl -H "X-API-Key: psk_your_key_here" "https://portsight.example.com/api/integration/devices?limit=500&offset=0"
```

- `limit` is the page size, 1 to 1000, 500 when left out. `offset` is the number of devices to skip.
- Devices come in a fixed order, and `total` is the count of the whole list, so a caller reads page after page until it has `total` devices.
- Archived switches and switches with no address are left out. Inactive switches are included, with `is_active` false.
- Every time is UTC.

Use HTTPS (section 16.5). The key travels in a header, and whoever can read the traffic can read the key.

| Answer | Meaning |
|---|---|
| `200` | The device list. |
| `401` | The header is missing, or the key is not recognised. A deleted key gets this answer too. |
| `403` | The key is disabled, or the request came from an address that is not on the key's list. |
| `422` | `limit` or `offset` is out of range. |
| `429` | More than 120 requests in one minute on one key. The `Retry-After` header says how many seconds to wait. |

**Managing keys.** **Disable** refuses the key at once and keeps it, so **Enable** brings it back. **Delete** is permanent. **Edit** changes the label and the allowed addresses, never the key itself. There can be 20 keys. The table shows when each key was last used and from which address. That address is the one to put on the key's list.

**Behind your own proxy.** When Port-Sight sits behind your own reverse proxy or load balancer, every request arrives from the proxy's address until `TRUSTED_PROXY_CIDRS` is set (section 2.8). The **Last used** column shows the address Port-Sight sees.

**In the audit log.** Creating, changing and deleting a key each write an entry (`api_key.create`, `api_key.update`, `api_key.delete`). Use writes `api_key.used` once per key per hour, not once per request. A refused request writes `api_key.denied` (a disabled key, or a wrong address) or `api_key.rejected` (a key Port-Sight does not know), also once per hour at most. The key is never written to an entry.

---

## 3. Switch management

Every switch Port-Sight monitors is added on **Admin > Network > Switch Management**. The user guide's section 4.4 Adding switches shows the dialogs step by step; this chapter covers the decisions behind them.

### 3.1 What a switch needs before you add it

Port-Sight only reads. It needs SNMP read access from the Port-Sight server's address (UDP 161 through any firewall or management ACL), and three lines on the switch make everything it does more reliable. The Add Switch dialog lists them under **Three switch settings worth having first**:

```
snmp-server ifindex persist
snmp ifmib ifalias long
snmp-server group <v3-group> v3 priv context vlan- match prefix
```

- `snmp-server ifindex persist` keeps interface index numbers stable across reloads. Port-Sight identifies every port by switch and index, so without it a reload of an older IOS switch can attach port history, tags and map bindings to the wrong ports. Catalyst 9000 and IOS-XE keep indexes stable by default; the line is harmless there.
- `snmp ifmib ifalias long` stops IOS cutting interface descriptions off at 64 characters when it reports them over SNMP.
- The `context vlan-` line, on IOS-XE with SNMPv3, lets Port-Sight read the MAC address table of every VLAN rather than VLAN 1 only. Find Host and Top Talkers rely on it (section 4.4). `<v3-group>` is the group Port-Sight's SNMPv3 user belongs to (`show snmp user` shows it). Classic IOS needs nothing.

Also check that the switch reports a sensible `sysName`: Port-Sight names each switch from it.

### 3.2 SNMP settings

- **SNMPv3** is the recommended choice. Port-Sight uses the **authPriv** level only: a username, an authentication password and a privacy password are all required. Authentication is **SHA** (default) or **MD5**; privacy is **AES** (default, AES-128) or **DES**. SHA-2 and AES-256 variants are not offered. The SNMP port defaults to 161.
- **SNMPv2c** takes a community string. It travels in clear text, so keep it to a protected management network. The assistant's diagnosis lists switches still on v2c.
- All SNMP credentials are stored encrypted with the installation's encryption key (section 1.8). They are never returned by the API or shown again; the edit dialog does not fill them in. Its three secret boxes (community string, SNMPv3 authentication password and privacy password) start empty. A box that says **Stored - leave blank to keep** has a value stored, and leaving it empty keeps that value; **Not set** means none is stored; typing a value replaces what is stored.
- Switches may share an SNMPv3 username without sharing passwords or protocols. The availability heartbeat and the map-link cycle use one SNMP engine for each distinct set of credentials (username, passwords and protocols together), so every such switch is reached. Before 2.20.5 only the first of them answered and the others failed with a wrong-digest error.

### 3.3 Adding switches

**Add Switch** takes the IP address, SNMP port, location, SNMP settings, and optionally an asset tag and a site tag. The switch is saved straight away without contacting it; it is named after its IP address until the first successful poll, which replaces the name with the switch's `sysName`. Poll it (its row's **Poll**) to check the credentials. The first successful poll also runs a hardware inventory poll for that switch, so its model, serials and stack members appear at once.

An IP address that another switch already uses is refused.

**Bulk Add** has two tabs:

- **IP Range.** A start and end address (up to 1,024 addresses) and one set of SNMP credentials. **Preview Range** lists what will be tried. Each address is probed with a single SNMP request (3-second timeout, no retries, 25 at a time); addresses that answer are added, the others are skipped with "No SNMP response". This is the quickest way to bring in a management subnet.
- **CSV Import.** **Download Template** gives `switch-import-template.csv` with the columns `ip_address, location, asset_tag, site_tag, snmp_port, snmp_version, snmp_community, snmp_username, snmp_auth_protocol, snmp_auth_password, snmp_priv_protocol, snmp_priv_password` and two example rows. Rows without an `snmp_version` use the shared credentials on the form. Quoted fields are handled (a location of `"Building A, Core"` stays in one column).

Both finish with **Added**, **Skipped** and **Failed** counts and a reason for each skipped or failed row: an address already in Port-Sight, a duplicate inside the same file, a failed probe, or the licence's switch limit reached. Each row is saved on its own, so one bad row does not undo the rest. A row naming a site tag that does not exist is added without it, with a warning.

The licence's switch limit (chapter 13) counts active, non-archived switches. When it is reached, the add buttons are disabled.

**Strip domain** (the checkbox above the list) removes the DNS suffix from `sysName` at each poll, so `sw1.example.com` shows as `sw1`. It is on by default; untick it if two switches share a short name.

### 3.4 Editing one switch or many

A row's **Edit** changes the IP address, SNMP port, SNMP settings and location. Location and asset tag can also be edited in place by clicking them in the list.

**Secrets when editing.** A blank secret box is never sent, so saving a switch without typing in a box keeps the stored value. Changing the SNMP version needs the new version's credentials in the same save: the dialog refuses with "SNMPv2c needs a community string." or "SNMPv3 needs an auth password and a priv password." (and "SNMPv3 needs a username." when the username is empty). The server also refuses an empty or whitespace-only secret in any request; in **Edit selected** a blank box simply means **Leave as is**. Before 2.20.2 the masked box held a placeholder value, and clicking into it and saving could blank the stored password. If a switch started failing authentication after an edit made on an earlier version, enter its credentials again and poll it.

**Edit selected** changes many switches at once. Tick the rows, click it, and change any of: device role (section 3.10); SNMP version, port, community string, SNMPv3 user, protocols and passwords; site; location; polling on or off; tags to add or remove. Every field starts as **Leave as is**, and only the fields you change are applied, so you can rotate credentials across half the fleet without touching anything else. Name, IP address and asset tag are per device and are not offered. The same checks as the single form apply, and the audit log records one entry per switch. Use **Poll Selected** afterwards to prove new credentials.

**Polling off** (from Edit selected) keeps a switch, its history and its settings but leaves it out of every scheduled and fleet-wide poll and the availability heartbeat; the list marks it **[inactive]**. Turn polling back on the same way.

**Turning polling on counts against the licence.** Putting a deactivated, non-archived switch back into polling, from a row's **Edit** or from **Edit selected**, uses a place in the device limit exactly as adding a switch does (chapter 13). A bulk edit that would take the number of active switches over the limit is refused as a whole and nothing is changed; the message reads "Device limit reached: the license allows N active switches, M are active and this change would activate K more." A single switch at the limit is refused with "Device limit reached (N). Upgrade your license to add more switches." Without a valid licence or trial, adding and activating are both refused with "License expired or missing. Adding or activating switches is disabled." Turning polling off is never refused.

### 3.5 Archiving and deleting

When a switch leaves the network for good you have two choices:

- **Archive** (a row's **Archive**, then type the switch's name and confirm **Archive permanently**) keeps its history and takes it out of everything current: polling, counts, reports and the licence's switch count. Its name and IP address are freed, so a replacement can reuse them. Archiving is one-way: there is no un-archive. Archived switches are listed, read-only, on **Admin > Network > Archived Switches**, each linking to its historical page.
- **Delete** removes the switch with its interfaces, poll history and tag assignments, permanently. The tag assignments of its ports go with it. A single row asks for confirmation; **Delete Selected** asks you to type `DELETE`. Archive instead whenever the history might be wanted later.

### 3.6 The hardware-change banner

Port-Sight records the serial number of every chassis and stack member. When a poll sees a different set, it does not act at once: Poll History records "Possible hardware change ... will confirm on next poll", the switch row shows the change is waiting for confirmation, and its page offers **Re-poll to confirm**. Only when a second poll sees the same change does Port-Sight treat it as real. Polling of that switch then pauses, a banner on its page asks how to proceed, and a banner across the app ("N switches have pending hardware changes") links to Switch Management with the **Pending HW Review** filter applied.

The banner names the kind of change (whole chassis swap, stack member removed, stack member replaced, or stack composition changed) and offers the answers that fit it:

- **Keep the data, retire what is gone** (stack member removed, or composition changed): accepts the new serials, keeps every row, its history and the asset tag, polls the switch, and marks the interfaces that poll no longer sees as retired (section 3.7). Use it when a stack member or line card was removed on purpose.
- **Acknowledge as RMA, keep data** (a member replaced, or the whole chassis swapped for the same model): accepts the new serials and keeps all history; the old asset tag is kept as the previous asset tag. Port-Sight does not check that the replacement is the same model, so use it only for like-for-like replacements.
- **Archive old, create new entry**: archives the current record with its history and creates a fresh switch with the same IP, name and SNMP settings (but no asset tag), polled at once. A device role you set by hand is kept on the new record, and so are the switch tags a person assigned (the site tag, maintenance, non-production and any custom tags). Tags that a tag rule or an automatic process put on the old record are not copied; they come back at the next rule pass or poll. The archived record keeps all of its own tags for history. Use it when a different device took over the address.
- **Purge data, keep this switch entry**: deletes the switch's interfaces, poll history and component history, keeps the entry and its settings, and re-polls from scratch. The old asset tag is kept as the previous asset tag.

Each answer asks for a second click to confirm, and every answer is recorded in the audit log.

### 3.7 Retired interfaces

When a poll no longer sees an interface that it saw before (a FEX unplugged, a line card pulled, a stack member removed), the interface is **retired**, not deleted: but only when the previous successful poll did not see it either, so one truncated walk never hides ports. A retired interface that comes back is restored on the spot.

Retired interfaces leave every present-state count: dashboard totals, Fleet Overview, the Capacity Planner, Report Builder, the VLANs report, Low Port Availability, the Reclaim Report and tag rules. History keeps them, so the Usage Trend does not rewrite the past. The switch page folds them away ("N no longer on this switch", with a toggle to show them, each marked **gone**).

### 3.8 Dell stacks and service tags

Dell N-series stacks mirror the master unit's serial onto every chassis entry in the standard Entity MIB, which would make a master election look like a chassis swap. When Port-Sight sees repeated chassis serials it reads Dell's per-unit table instead, so each unit keeps its own serial and an election raises nothing. The Dell **service tag** of each unit is read the same way and shown in the stack hover on the switch page and on its **Hardware** tab, which is where a Dell support case or an asset reconciliation needs it. If the per-unit table cannot be read in one cycle, the stack's identity is treated as unknown for that cycle rather than changed. Service tags are best effort: a unit whose tag cannot be read simply shows none.

### 3.9 When a new switch will not poll

Poll History (Polling page, **History** tab, filter **Failed**) shows the reason for each failed poll.

- **"SNMP error" with a timeout**: nothing answered. Check that the switch's SNMP access list includes the Port-Sight server's address, that no firewall drops UDP 161 between them, and that the address is right. The availability heartbeat's single 3-second request often shows this first.
- **"SNMP error" naming authentication, an unknown user or a wrong digest**: the request reached the switch and was refused. Re-enter the username and both passwords, and check the protocols match the switch's user (SHA with AES is the usual pair).
- **"Config error"**: Port-Sight could not use the stored settings, most often because the SNMP credentials were encrypted with a different key (after a restore onto a new server, section 1.8). Re-enter the credentials.
- **"Poll timed out after 120s"**: the switch answered but too slowly to finish within the per-switch limit; it is usually a very large or very busy switch. Poll it on its own to see whether it completes.
- **The poll works but the MAC table is "not permitted"**: add the `context vlan-` line (section 4.4).

---

### 3.10 Device role

Everything Port-Sight polls over SNMP is a row on Switch Management, but not everything is a switch. Since version 2.20 each record has a **device role**: Switch, Firewall, Router, Wireless or Other.

- **Set automatically.** At every poll Port-Sight reads the device's model and system description and classifies it from a vendor table: Cisco Firepower, ASA and FTD, Palo Alto, FortiGate, Juniper SRX, Check Point and Meraki MX are firewalls; Cisco ISR, ASR and Catalyst 8000 and Juniper MX are routers; Cisco AIR, Catalyst 9800 and other wireless controllers and Meraki MR are wireless; everything else is a switch. The list shows the detected role, and the edit dialog's first option reads *Automatic (detected: Firewall)*.
- **Override when the table is wrong.** Pick a role in a row's **Edit** or in **Edit selected**; the list marks it *manual* and no later poll changes it. Choose *Automatic* again to return to detection.
- **What the role changes.** Port-capacity figures count switches only: the Dashboard's switch and port cards and Low Port Availability, the Capacity Planner and the Reclaim report. Everything about a device rather than its ports keeps every role: availability and reloads, maps, Find Host, Top Talkers, outages, the Switches report and Fleet Overview. The Dashboard says how many non-switch devices it left out of port figures.
- **Filter and export.** Role pills on Switch Management, a Role column in the list and in the CSV export, and `role=` on the switches API.

## 4. Polling

Every figure in Port-Sight comes from SNMP polls. The user guide's chapter 8 Polling describes the Polling page and Poll History for day-to-day use; this chapter covers the schedules, limits and side polls an administrator tunes.

### 4.1 The polls that run

| Poll | What it reads | When |
|---|---|---|
| Interface poll | Interface state, counters, VLANs, port mode, PoE, `sysName`, uptime, neighbours | On the schedule (default daily at 02:00) |
| Hardware poll | Entity MIB inventory: chassis, stack members, modules, serials, models, base MAC, SVI addresses | Every 30 days by default |
| Host tracking poll | MAC address tables per VLAN and ARP tables, for Find Host | 06:00 and 18:00 by default |
| Map link poller | Counters of interfaces bound to map links or tracked for Capacity Trends | Every 5 minutes by default |
| Availability heartbeat | One uptime read per switch | Every 5 minutes by default |

Every interface not on a map or tracked is updated by the interface poll only.

The interface poll also reads the SNMP engine's running time (`snmpEngineTime`, one small extra read per poll, optional). `sysUpTime` is a 32-bit counter that starts again every 497 days; the engine time, counted in seconds, tells the poller how many times that has happened, so "Last reload", days since reload and the uptime in Poll History are the true values on switches that have been up longer. A switch that does not answer the object keeps the earlier behaviour. After the first poll on 2.20.4, the Last reload of long-running switches moves back to the real date, and the Switch Reloads list no longer shows a counter restart as a reload. **A switch that cannot state its real uptime (2.20.5).** On some switches the engine time cannot be used either, for example when the SNMP engine restarted long after the boot after a supervisor switchover. The poll then also reads the up time of the switch's modules (`cefcModuleUpTime`, optional). When the longest clock beats the corrected uptime by more than a day, Port-Sight stores that moment as "running since at least" (`switches.running_since_floor`) and the pages read `Last reload: before 6/6/2026 (more than 778d ago)` or `before 6/6/2026 (>778d)` with a hint, instead of a false reload date. The "reloaded within the period" highlight and the planner's reload age use that date, the interface page's "Avg In/Out (since boot)" shows a dash, and the assistant says "up at least N days". The exact reload date of such a switch is only in its own `show version`. The poll writes one INFO line when a floor exists or the engine time was set aside, for example `Uptime clocks for core-sw1: sysUpTime 12.4 days (corrected 778.9 days), engine time 778.9 days, longest module up time 781.2 days, running-since floor 781.2 days`; when the engine time was ignored the reason follows it as "(not used: smaller than sysUpTime (the SNMP engine restarted after the boot))".

What a poll will and will not save:

- **Last change dates after a long uptime.** A switch that has been up for more than 248 days now gets correct "last changed" dates for its ports. Before 2.20.2 the values were read as zero after day 248 of uptime, and after the uptime counter wrapped (at about 497 days) new dates came out 497 days too early. After the first polls on 2.20.2 some "unused since" dates therefore move forward to the true date. A port counts as changed only when the switch reports a different value than at the previous poll.
- **An incomplete SNMP answer is not saved as fact.** A switch can stop answering part-way through a table. If the interface list itself is incomplete, the poll is recorded as failed with a message that names it ("Interface table walk incomplete: N of about M rows (reason); stored data left unchanged") and nothing stored is touched. If only some columns were incomplete, the poll succeeds, the previous values are kept for those columns, and Polling History shows a warning beside the successful poll, for example "Warnings: Incomplete SNMP walk, values kept from the previous poll: ifAlias, VLAN". A counter is a reading at one moment, so an incomplete counter walk leaves it out for that poll ("Warnings: Incomplete SNMP walk, no counter reading this poll: ifHCInOctets") instead of carrying an old value forward.
- **Port descriptions in other character sets.** A description typed in Latin-1 or Windows-1252 (for example with an accented letter) now shows as text. It used to be stored as a hex dump.
- **Credentials that no longer decrypt.** If the server's `CREDENTIAL_ENCRYPTION_KEY` is not the one the stored SNMP credentials were saved with, typically after a restore onto a new server, the poll fails with a message that says so and the availability report does not count it as an outage (sections 1.8 and 8.6).

### 4.2 Schedules

On **Admin > Network > Polling**, tab **Schedule**:

- **Interface polling.** **Polling Enabled**, then **Frequency** hourly, daily or weekly, an interval (every N hours or days), a day for weekly, and a start time. Hourly runs at fixed hours counted from the start hour: a start of 02:00 every 4 hours runs at 02:00, 06:00, 10:00, 14:00, 18:00 and 22:00. A fresh installation polls daily at 02:00. Most sites move to every one to four hours once the fleet is in. Under the form, a line such as **Runs every day at 02:00, 06:00, 10:00, 14:00, 18:00, 22:00.** lists the run times of the saved schedule, in the display timezone. **Every N hours** covers the whole day from the start hour and wraps past midnight: a start of 20:00 every 4 hours runs at 00:00, 04:00, 08:00, 12:00, 16:00 and 20:00. When 24 is not a multiple of N, the gap that ends at the start hour is shorter than the others (every 5 hours from 02:00 runs at 02:00, 07:00, 12:00, 17:00 and 22:00, then waits 4 hours), and the page says so. **Before 2.20.2 the run times earlier in the day than the start hour were skipped, so an installation with such a schedule polls more often after the update than it did before.** If that is too often, raise N or change the start hour and save. **Every N days** is a true N-day cadence, counted without a break from a fixed date (every 7 days is always a Monday). It used to follow the day of the month, so "every 2 days" ran on the 31st and again on the 1st. The largest values are 23 hours and 30 days. A schedule saved by an earlier version as every 24 hours or more keeps running once a day at its own start time, as it did before; the page says so and asks you to save it as Daily. If a stored schedule cannot be used at all (for example every 31 days), the page shows "The stored poll schedule cannot be used: ..." and polls run every day at 02:00 until you save a valid schedule.
- **The interface schedule runs in the display timezone** (Settings, **General** tab), like the host tracking poll and backups; the form's label names that zone. Changing the display timezone moves the schedule with it. Installations that upgraded from a version before 2.20.1 ran this schedule on UTC; after the upgrade the same start time means that time in the display timezone. The **Custom** range on the Poll History tab reads its two dates in the display timezone too: whole calendar days from the start of the first to the end of the last, not in the browser's zone.
- **Hardware inventory.** Manual only, weekly, monthly (default, every 30 days) or quarterly. The next run is due that many days after the fleet's hardware was last polled, and the page shows it as **Next scheduled hardware poll:** with the date and time. It no longer depends on when the backend started: before 2.20.2 every restart or update began the count again, so an installation that updated more often than the interval never ran its scheduled hardware poll. The due time is kept across restarts and updates. A poll that is overdue, or has never run, starts a few minutes after the backend starts; if another poll is running at that moment, it tries again 15 minutes later. **Poll All Hardware Now** runs one at once.

**Poll All Now** runs an interface poll of every active switch immediately. A switch's own **Poll** button, or **Poll Selected** on Switch Management, polls just those.

Only one fleet-wide poll (interface or hardware) runs at a time. Starting another from any button is refused with "A poll is already running. Wait for it to finish."; a scheduled poll that comes due during one is skipped. Single-switch polls are not affected.

### 4.3 Concurrency, timeouts and cost

- **Max concurrent polls** (Settings, **Polling** tab; default 25, range 1 to 200) is how many switches are polled at once. Raise it carefully: each concurrent switch costs memory on the server. The value is read at the start of every fleet poll, whether you start it from the Polling page or it runs on schedule. A switch waiting for a free slot is not timed: its 120-second limit starts when it gets a slot. Before 2.20.2, with a low value, the switches at the back of the queue were recorded as "Poll timed out after 120s" before they had been tried.
- Switches are started in batches of 15 with a short pause between batches, so a fleet poll does not look like a network scan to an intrusion detection system.
- Each SNMP request waits 10 seconds and is retried once. These are fixed.
- One failing switch never stops the others; its failure is recorded in Poll History and the poll carries on.
- Poll results and port usage snapshots are kept for the **Port Usage History** retention (Settings, **General** tab; default 18 months, 1 to 120) and pruned daily at 03:00 UTC.

### 4.4 Host tracking and MAC table coverage

Find Host's data comes from its own poll, separate from the interface poll so the per-VLAN table walks it needs do not lengthen the regular poll. For each switch, best effort and with its own time budget, it reads:

- the **MAC address table per VLAN**, for VLANs with at least one access port that is up, at most 40 VLANs per switch, three at a time; trunk-only VLANs are skipped;
- the **ARP table** on switches that route;
- **LLDP-derived switch MACs**: when an LLDP neighbour is a switch in inventory, its base MAC is recorded at the port that sees it.

On the Settings **Polling** tab, **Host tracking poll (MAC tables and ARP for Find Host)** turns it on or off (on by default), and **Run at** sets 1 to 12 comma-separated `HH:MM` times (default `06:00,18:00`). These times are in the **display timezone**, like the interface schedule; choose times that fall between your interface polls. **Run host tracking poll now** on the Polling page starts one immediately. Each run appears in the Poll Events card on the History tab, labelled **Host tracking**.

The Polling page shows a fleet-wide **MAC table coverage** line: how many switches read their MAC table, and how many are unauthorized, failed, skipped or not yet polled. **Show config** gives the line that unauthorized switches need:

```
snmp-server group <v3-group> v3 priv context vlan- match prefix
```

`v3 auth` on the same line works too. No access list is needed on the context line. If a switch stays unauthorized with the line in place, check the context entry's read view in `show snmp group`; some IOS-XE releases give a context entry no view unless one is named (`... context vlan- match prefix read <view>`). Each switch's page shows the same status as a chip (**MAC table: polled** or **MAC table: not permitted**). A switch that reads "ok" with no MAC entries is not failing: its hosts are on trunk ports, which are skipped, or have aged out of the switch's table.

Find Host keeps only each host's current location; there is no move history. It does remember which MAC addresses held an IP address, so a search by IP can show the current holder first and earlier holders after it (user guide, chapter 11). Those address sightings are removed by the nightly cleanup (03:00 UTC, with the poll history cleanup) once nothing has seen them for 90 days. Catalyst Center as a second source is covered in section 4.6.

### 4.5 Neighbour discovery and the SSH terminal

On the Settings **Polling** tab:

- **Collect CDP/LLDP neighbors during polls** (on by default) is the master setting for neighbour, port-channel and subnet discovery. Maps, Find Host's switch links and subnet derivation (section 7.4) all depend on it.
- **Auto-tag inter-switch links as uplinks** (on by default, unavailable while collection is off) tags a port `uplink`, and so leaves it out of unused-port and reclaim counts, whenever CDP or LLDP shows it connects to another switch or router. Turn it off to tag uplinks by hand or by rule only; the automatic tags clear at the next poll. A wireless access point is not an uplink. An access point is recognised by the LLDP "WLAN access point" capability, or by the model or platform text it reports: Cisco Aironet access points and bridges (AIR-AP, AIR-CAP, AIR-LAP and similar), Catalyst 9100 and Cisco Wireless 9100 series (C9120, C9130, CW9162), Cisco industrial wireless (IW9167, IW3702), Meraki MR (MR46), Aruba access points (AP-515, IAP-) and any text that says "AP Software" or "access point". Wireless LAN controllers (the AIR-CT series, for example), switches and routers are still infrastructure. When CDP and LLDP both report the same device on a port, one answer applies to both. Before 2.20.4 every neighbour that advertised bridge or router capability, an access point included, made its port an uplink, so ports with access points left the unused-port and capacity figures. The 2.20.4 upgrade removes the automatic uplink tags from those ports (a tag a person or a rule assigned stays). Port totals on switches with access points therefore go up after the upgrade; this is the correction, not a change in the network.
- **SSH terminal** (on by default) lets admins open a terminal to a switch from its page (user guide, chapter 13 SSH Terminal). Turn it off where the Port-Sight server has no SSH path to the switches: the button disappears for everyone and the server refuses terminal connections.

How the SSH terminal is built, for your security review:

- Each person signs in to the switch with **their own** credentials, every session. They are sent once over the encrypted connection, handed to the SSH session and dropped; they are never stored or logged. Your AAA server therefore attributes every command to the real person, which is why there is no shared SSH account.
- Admins only, enforced by the server.
- **Audited, not recorded.** The audit log gets one entry when a terminal opens (user, switch, client address) and one when it closes (duration, bytes, reason). Nothing typed or shown is kept.
- **Host keys are pinned on first use.** A changed key refuses the session and shows the new fingerprint; **Accept new key and reconnect** clears the pin and is audited. Verify before accepting if nobody changed the switch.
- **Limits:** one terminal per person per switch, 20 per server, 30 minutes idle; a terminal closes when the person's sign-in expires and when Port-Sight restarts.
- **Sign-in token.** The browser sends its Port-Sight sign-in token as the first message on the WebSocket, within 5 seconds, and never in the address, so it cannot reach a proxy's access log or a support archive. A connection that puts `?token=` in the address is refused, and at most 20 connections may be waiting to sign in at once. A terminal tab left open from before the update to 2.20.5 must be reloaded.
- **Network:** the Port-Sight server must reach each switch on TCP 22 with password or keyboard-interactive authentication allowed. No inbound port changes; the browser connection rides the existing web port. A reverse proxy of your own in front of Port-Sight must pass WebSocket upgrades for `/api/switches/*/terminal`.

### 4.6 Catalyst Center

Find Host works without Cisco Catalyst Center. Adding one enriches its results with what Catalyst Center knows, such as wireless clients. On **Admin > Network > Catalyst Center**, **+ Add Catalyst Center**:

- **Name**, shown as the source on Find Host results, and **Base URL** (for example `https://catalyst.example.com`).
- **Authentication**: **Service account** (one shared username and password, stored encrypted, used for every search) or **Each user signs in** (people sign in from the Find Host page; the resulting token lives in server memory for that session only, and the password is never stored).
- **Verify TLS certificate** (off by default; turn it on once the system presents a certificate your server trusts) and **Enabled**.

**Test** checks a service-account entry and reports the latency or the error; entries where each user signs in cannot be tested here. The Port-Sight server needs outbound TCP 443 to each Catalyst Center, and a read-only role is enough: nothing is written back. Several can be added; Find Host queries every enabled one. An unauthorized error from **Test** means the account is wrong or lacks API access; a timeout means the server cannot reach it on 443. If a center rejects the service account's token (it expired or was revoked), Port-Sight drops it, signs in again once and repeats the call; only when the center also rejects the fresh token does Find Host show "Catalyst Center '<name>' rejected the sign-in (HTTP <code>) even with a fresh token. Check the account and its role on that center." For an entry where each user signs in, the person is asked to sign in again. A client the center does not know is a normal answer, no result from that center, not an error.

### 4.7 Polling and the licence

Polling needs a valid licence or an active trial (chapter 13). Without one, scheduled interface and hardware polls are skipped, the poll buttons are disabled, and a manual poll request is refused. Everything already collected stays readable. Adding a switch, or putting a deactivated one back into polling, is refused in the same situation (section 3.4).

---

## 5. Tags and tag rules

Tags decide how Port-Sight groups switches and counts ports. The user guide's chapter 7 Tags, Labels, and Tag Rules describes the Tags and Tag Rules pages screen by screen; this chapter covers what an administrator needs to decide. Creating, assigning and removing tags, and everything about tag rules, is admin-only.

### 5.1 Scopes and categories

- **Interface tags** attach to ports.
- **Switch tags** (the user guide calls them labels) attach to switches.
- A switch tag with the category **Site** is a **site tag**: it becomes a filter pill on the dashboard and report pages, can limit tag rules to that site, carries per-site VLAN names, and groups the availability PDF by site.

The scope is fixed when a tag is created. Each tag has a fill colour (with transparency), an optional border colour and a text colour (automatic, light or dark).

**Start with site tags.** Two or three of them (one per building or campus) make every report page more useful at once, because any view can be scoped to one site with one click.

### 5.2 Reserved tags

Five tags are created with the application and cannot be renamed or deleted (their colours can be changed):

| Tag | Scope | What it does |
|---|---|---|
| `uplink` | Interface | Left out of unused-port counts and the Reclaim Report. Set by hand, by rule, or automatically from CDP/LLDP (section 4.5); a port with a wireless access point is not tagged automatically. |
| `exclude` | Interface | The port is not counted anywhere and is hidden from reports by default. Use it for management ports, stack links and phantom ports on empty module slots. The interface poll also sets it on phantom ports it recognises. |
| `admin-down` | Interface | Set automatically while a port is administratively shut down, removed when it comes back. Reports hide these ports unless their Admin-down toggle is on. |
| `maintenance` | Switch | The device is in maintenance right now: its downtime does not count against availability (chapter 8). Set by hand, by a maintenance window, or automatically for a switch that has never polled successfully. |
| `non-production` | Switch | Lab and test gear: still checked, but left out of the fleet availability figures. |

A tag of your own named `track` (interface scope, not reserved) has one special meaning: Capacity Trends samples every interface carrying it every 5 minutes. Create it once and assign it by rule, for example interface name `^Po\d+` on switches tagged `core`, to track every port-channel on your cores.

### 5.3 Tag rules

**Admin > Organize > Tag Rules** assigns tags automatically. A rule has:

- a **target tag**;
- a **field** to match: for interface tags Any Field, Interface Name, ifDescr, Description (alias) or VLAN; for switch tags Hostname, IP Address or Model;
- a **regular expression**, matched without regard to case;
- up to four **AND conditions** on Admin Status, Oper Status, Duplex, VLAN, Interface Name, ifDescr, Description, Port mode or Has Interface Tag, with equals, not equals, regex, is empty or is not empty. **Port mode = access** is the usual way to keep a rule off uplinks and trunks;
- an optional **site limit** (no sites selected means every switch);
- an **Enabled** switch.

The live **Pattern Test** panel shows what the rule would match as you type; save only when the matches are what you expect. Rules run after every poll, and **Apply Rules** runs them at once. Disabling or deleting a rule clears the tags it assigned. There is no rule priority: rules do not compete, each one simply adds its tag where it matches.

A poll never takes over what a person entered. It never removes a tag a person assigned and never overwrites a note a person typed; a rule changes only the assignments it made itself. A manual `exclude` stays in force on a port that a rule also matches. The reason a rule gives for a tag, for example "Auto-uplink: Interface Name matched /^Po/" or "Auto-uplink: CDP/LLDP neighbor core-sw1", is kept apart from the person's note, in its own field that is rebuilt at every poll and cannot be edited. It is shown as a second, muted line under the person's note, and a CSV export puts both in the one Notes cell, the person's note first, then ` | `, then the explanation. Saving a rule checks its pattern and the pattern of every regex AND condition ("Invalid regex: ..." for one that does not compile or is longer than 500 characters). A pattern that takes too long to evaluate on a switch is skipped for that pass: the tags the rule already holds stay as they are and the backend log names the rule by number (never its pattern). The Pattern Test panel refuses such a pattern with "This pattern takes too long to run against your devices, so a rule using it would be skipped. Simplify it: a repeat inside a repeat, such as (a+)+, is the usual cause."

### 5.4 Who assigned a tag, and keeping a rule off

Every assignment records its source: by hand, by a rule, by neighbour discovery (automatic uplinks), by the poller (phantom ports), automatically (maintenance for a switch that never polled, and the `admin-down` tag the poller puts on and takes off by itself; the poller never removes an `admin-down` tag a person assigned, and does not put it back where a person removed it), or by a maintenance window. Hover a tag chip on the switch page to see which, and when.

Removing a tag that a rule, neighbour discovery or the automatic maintenance put on records a **kept off** marker for that port or switch and that tag, so it is not put back at the next poll. Clear the marker from the chip to let the rule apply again. Removing a tag you added by hand leaves no marker.

### 5.5 Tags on many switches at once

On Switch Management, each row's **+** in the Tags column opens a tag picker for that switch, and **Edit selected** (section 3.4) adds or removes tags on every selected switch. The **Members** button on the Tags page shows every switch or interface carrying a tag and whether each assignment is manual or automatic.

### 5.6 Tag counts and deleted switches

The number beside an interface tag on the Tags page equals the list the tag opens: it counts present interfaces on active, non-archived switches only. A retired interface (section 3.7), an archived switch's ports and the ports of a switch with polling turned off are not counted.

Deleting a switch (section 3.5) also removes the tag assignments and kept-off markers of its ports, and so does any other removal of interfaces. Versions before 2.20.4 left those rows behind, which inflated the counts and showed as "Interface #123" in the Tags page's member list. The upgrade to 2.20.4 removes the rows that earlier deletions left; nothing needs to be done by hand.

---

## 6. Reports and saved reports

Every report in the Reports and Inventory sections of the sidebar is open to every signed-in user; the user guide's chapters 6a Built-in Reports and 6b Port Search and Report Builder describe them. This chapter covers the parts that belong to administrators: the settings behind the reports, the admin-only actions inside them, and the Emergency Location export.

### 6.1 The settings behind the reports

On **Admin > System > Settings**, tab **Reports**:

- **Capacity Planning: Growth overhead** (default 20%, 1 to 100). The headroom the Capacity Planner adds to current use before it recommends a switch size.
- **Budgetary Pricing: Cost per 48-port switch** (default 3,000). The figure the Capacity Planner uses to estimate the savings of consolidating switches. Set it to what your organisation actually pays so the PDF holds up in a budget discussion. Every signed-in user sees these two figures in the Capacity Planner and the Port Usage Trend page, not only administrators; only administrators change them.
- **Saved Reports Schedule.** **Enable scheduled refresh** (off by default) re-runs every saved report hourly (at a minute you choose), daily or weekly (on a day you choose) so the row counts on the dashboard are current. The time is in the display timezone, like the interface poll; saved reports are also refreshed after every scheduled poll.

On the **General** tab, **Port Usage History** (default 18 months) is how far back the Usage Trend and poll history reach (section 4.3).

**The "used" threshold is not a server setting.** How many days without activity make a port "unused" is chosen on the dashboard (30 to 365 days, default 120) and remembered per browser. Each person can pick their own; tell your users which figure your organisation plans with.

### 6.2 Saved reports and the dashboard

Anyone can save a Report Builder report. Only its creator or an admin can edit or delete it, mark it as a favourite, or mark it **critical**. The same holds for its stored count, the figure the dashboard card shows: running a report that someone else saved changes the count only if you are an administrator (the server answers 403, "Only the creator or an admin can change this report", to anyone else). The refresh of saved reports still updates every report's count. The dashboard's **Watched Reports** card shows favourite and critical reports, critical first, and leaves out reports whose last run returned no rows.

Saved and custom reports hide ports tagged `exclude` by default, so the dashboard's counts and an opened report always agree. A numeric condition given a non-numeric value (port speed = "abc") returns no rows rather than an error.

A saved report stores the true number of matches. When a run has more matches than the Report Builder shows (it keeps the first 2,000 rows), the count is still the full number, and a run that fails leaves the stored count unchanged. Two Report Builder conditions, Device Role and Counted on the Dashboard (not in maintenance or non-production), let a saved report follow the dashboard's own scope. The built-in **Failed to Poll** report now counts only the devices the dashboard counts, so a switch in maintenance no longer shows as a failure. Reports saved earlier from that built-in report are updated by the 2.20.4 upgrade (migration 0910): only a report whose single condition is Last Poll Succeeded = No gets the extra condition, and a report that a person changed is left alone.

### 6.3 Admin-only actions inside reports

- **VLANs:** setting the canonical name of a VLAN, per site.
- **Hardware Assets:** the Emergency Location (E911) tab (section 6.4).
- **Link Events:** acknowledge, un-acknowledge and delete (section 7.9).
- **Availability:** marking maintenance and false alarms, maintenance windows, the email buttons and schedule (chapter 8).
- **Outages:** deleting an outage, and logging or editing one unless the write role is opened to all users (chapter 9).
- **Capacity Trends:** any user can build boards. The business-hours window used for the daily business-hours average (07:00 to 19:00 UTC, weekdays) is not on the Settings page; if your hours differ enough to matter, contact support. A newly tracked interface has no samples until the next 5-minute cycle and no daily figures until the nightly roll-up at 00:20 UTC; the roll-up backfills earlier days from the regular poll history, drawn muted because they are coarser.

### 6.4 Emergency Location (E911)

**Inventory > Hardware Assets**, tab **Emergency Location (E911)**, is admin-only. It lists one row per active switch with the switch's base MAC address, a description (name, serial and SNMP location) and its SNMP location, ready for an emergency-call location service such as Microsoft Teams or an E911 location information service.

- The MAC address is the switch's **base (chassis) MAC** from the hardware poll, not a per-port MAC. A switch without one has not had a hardware poll yet; **Poll Hardware** fixes that.
- A stack reports one MAC, the active member's. A stack master change is picked up by the next hardware poll and shows in the change banner.
- **Export CSV** writes `e911-locations.csv` (MAC address, description, location; switches with a MAC only) and records what was exported as the baseline. From then on, administrators see a banner, "E911 location data changed since last export", whenever a MAC, description or location changes, with counts of changed, added and removed switches; it clears at the next export. Nothing is flagged before the first export. The tab reloads every time it is opened, and **Export CSV** writes the current rows: it reloads them just before writing the file. If a location changed while you were exporting, nothing is recorded as the baseline and the tab says "Locations changed while exporting. Export again." Export again to include the change.
- Nothing is emailed or pushed. Importing the file into your location service is always a deliberate step.

Keep each switch's SNMP location (`snmp-server location`) accurate: it is what the export carries.

---

## 7. Network maps, NetFlow and link events

Network maps, Top Talkers and Link Events are described for everyday use in the user guide (chapters 10 Network Maps, 14 Top Talkers and 15 Link Events). This chapter covers the admin side: who may edit, the settings, what each background job costs, how the subnet list behind a link is built, and how to run the flow collector.

### 7.1 Who can edit a map

- **Editing** a map (create, unlock, add or move nodes and links, bind interfaces, set a link's subnets of interest and Remote ACL, upload icons, save, delete) requires an admin account.
- **Map assets** (custom icons, backgrounds and legends) are uploaded from inside the map editor: PNG, JPEG, WebP or SVG, up to 2 MB each. Uploads are sanitised and identical files are stored once. From 2.20.2 the images are stored in the database, so they survive updates and are in every backup. An image uploaded before 2.20.2 is imported from its old file at the first start when that file is still there; when it is not, the asset list shows **Missing: upload again** under it. Upload the same file again and every map that uses it shows it again.
- **Viewing** the map list and any individual map is open to every signed-in user, the same as reports.

### 7.2 Map settings on the Maps and Links tab

Four cards on **Admin > System > Settings**, tab **Maps & Links**, cover maps and links:

- **Map Link Polling.** **Poll map link interfaces for live utilization** (on by default) enables the dedicated link poller. **Poll interval** is 1, 2, 5, 10 or 15 minutes (default 5). It polls only interfaces bound to a map link, so it adds no load for the rest of the fleet. **Keep samples for** sets how many days its 5-minute samples are kept (3 to 30, default 7). The nightly roll-up reads one day and the hour-of-week profile two, which is why the floor is 3. The Health tab on the System page shows how many samples are held.
- **Link Colour Bands.** Three percentages, **Yellow from**, **Orange from** and **Red from** (default 50, 70 and 85), set where a link changes colour and where a drill icon's status dot changes rank. Each band must be higher than the one before it; the page refuses a save that is out of order. There is no per-map override: this is one fleet-wide setting, and a change shows on every map at once.
- **Link Events.** The thresholds described in section 7.9.
- **Network Map Default Icons.** The fallback icon for each node kind (switch, router, firewall, cloud) when a node has no icon of its own. **Change** opens the icon picker; **Clear** returns to the built-in default.

Neighbour discovery, which maps depend on, sits on the **Polling** tab (see section 4.5).

### 7.3 What the map pollers cost

- **Neighbour and port-channel membership** are read as part of the regular and hardware polls, best effort, with a budget of about 20 seconds per switch, so one slow switch cannot stall the rest. A failure here never touches that switch's interface or hardware data.
- **The map link poller** is separate. It reads only interfaces bound to a link, on the interval above. Each rate is computed once per cycle, so the same physical link shows the same number on every map that draws it.
- When a link's samples have aged out, or before the first one lands, the link falls back to the regular poll's average.
- **Right after a restart** links show grey for one interval: the first sample has nothing to compute a rate against, so it is skipped rather than shown as zero.

**After upgrading an older installation**, run **Poll All** (or **Poll Hardware**) once. Neighbour and port-channel data is not collected retroactively, and the map editor's "Also link them" suggestions and its neighbour-matched interface picker both depend on it. If "Also link them" finds nothing, either neighbour collection is off or those switches have not been polled since they were added.

### 7.4 How the subnets behind a link are found

Top Talkers and Link Events need to know which IP subnets sit behind each mapped link. Port-Sight works this out from what it already polls; the map editor's **Subnets of interest** box (user guide, chapters 10 Network Maps and 14 Top Talkers) is where an editor shapes the result.

- **What is read.** During the regular hardware and neighbour poll every switch is read with the standard IP-MIB address table, which any vendor's layer 3 device answers. Access switches with no routed interfaces come back empty; that is expected. An interface named for a VLAN (`Vlan10`, or `Vl10` as IOS-XE abbreviates it) is recorded as that VLAN's SVI.
- **The on/off setting.** Subnet discovery shares the setting of neighbour and port-channel discovery (section 4.5). There is no separate setting for it.
- **Which end is downstream.** In order: the end whose port carries the `uplink` tag when only one does (this is what decides a port-channel); when both switches have SVI data, the end with fewer SVIs; when both have matched neighbours, the end with fewer neighbours; the end that has access ports when only one does; otherwise both ends' subnets are listed and the editor unticks what does not belong.
- **Finding each VLAN's subnet.** For each VLAN on the downstream switch Port-Sight looks, and stops at the first hit: an SVI on the downstream switch itself; on the switch at the other end of the link; one CDP/LLDP hop away; two hops away (the common case where a floor switch's distribution switch has no SVI but the core does); anywhere else in the fleet. When a step finds more than one subnet for the same VLAN id, the hosts that Find Host has seen on the downstream switch decide; if they do not, every candidate is shown with a `?`.
- **Suggestions.** Below the derived list the editor offers, unticked, the VLANs that could sit behind the link: first the access VLANs of the switches one hop beyond the downstream switch, then the downstream switch's own VLAN database. With VTP a switch can carry the whole domain's VLAN list, so the second group can run long; it collapses past 20 entries, and the combined list stops at 300.
- **Overlaps are refused.** Two watched subnets on one link may not overlap (watching a /16 and a /24 inside it would count the same traffic twice). The editor warns as you type and the save is refused with both networks named.
- **A network no switch can report** (a VPN pool, a DMZ behind a firewall, anything whose gateway is not a polled switch) never appears by itself. Type it into the Subnets of interest box on the link or NetFlow icon that represents that device; this works even when nothing is bound to it, which is normal for a firewall.
- **"No subnets shown"** is almost always one of two things: the downstream switch has no access VLANs yet, or no layer 3 device carrying that VLAN's SVI has been polled since the feature arrived (run **Poll Hardware** once). With neighbour discovery off nothing here works.

### 7.5 The flow collector container

A fourth container, `flow`, receives NetFlow v5 and v9, IPFIX and sFlow from your switches, routers and firewalls, and keeps a rolling 15-minute in-memory summary of the busiest conversations for each subnet of interest. **It stores nothing.** No flow record and no aggregate is written to disk or to the database; when a minute rolls out of the window it is gone. The backend sends the collector the current list of subnets of interest once a minute and reads its results through the normal, signed-in API. The container has no login of its own and is reachable only from the other Port-Sight containers. If it is missing or unreachable, the rest of Port-Sight runs normally.

- **Port.** One UDP port for every flow protocol: `FLOW_PORT` in `.env`, 2055 by default (2056 on a beta installation running beside production on the same host, so an exporter feeding both lists the host twice).
- **Firewall.** Open inbound UDP from each exporter to the Port-Sight host on that port. Nothing else ever needs to reach the collector.
- **Sizing.** Budget two CPU cores and 2 GB of memory. The compose file caps the container at exactly that (`FLOW_CPUS` and `FLOW_MEM_LIMIT` in `.env` override it), so a flow storm cannot starve the rest of the stack. CPU runs out before memory: roughly 10,000 records per second per core is the practical ceiling. For scale, one unsampled campus core sends five to seven thousand flows per second. If memory still runs short the collector sheds detail (fewer conversations per minute, folded into "other") rather than failing, and the Status card's **Memory** row says so. Pruning the subnets you watch is the biggest lever; a 1:100 sampler on a very large core is legitimate, since sampling lowers the rate without changing which conversations rank highest.
- **After every update** the `flow` container gets a new internal address, and an exporter that never stops sending keeps the kernel's old UDP tracking entry alive. `update.sh` clears it for you when the `conntrack` tool is installed (`apt-get install -y conntrack`, once) and prints a note when it is missing. If you update by hand, run `conntrack -D -p udp --dport 2055` (your `FLOW_PORT`) afterwards. The symptom is the "Flows have stopped arriving" card.

### 7.6 Turning NetFlow on

New installations start with NetFlow **off**, so a site that never configures an exporter sees no NetFlow cards or warnings anywhere. **Admin > Network > Flow Collector** then leads with a **NetFlow is off** card: a checklist, then the **Enable NetFlow** box. Items tick live where Port-Sight can tell:

1. **Collector container reachable** (live, with the reason when it is not).
2. **UDP port** open from the exporters (a reminder; Port-Sight cannot see your firewall).
3. **Docker userland proxy** checked once (section 7.8).
4. **At least one exporter** sending (live).
5. **Subnets to watch** derived from your maps (live).

The rest of the page stays visible while NetFlow is off, so you can name exporters and set ignore rules first. Once on, the **Enabled** box on the Status card is the same setting: turning it off pauses the subnet push and hides every map's Top Talkers glyphs, but leaves the container running, which is useful during a firewall change.

**Configure exporters for ingress only.** Port-Sight sums every record an exporter sends for a pair of addresses and keeps no interface dimension; that is what keeps its memory bounded. A device that exports the same traffic as it enters and again as it leaves is counted twice, and its byte figures read about double. Rankings stay right; volumes do not. Apply the flow monitor in the input direction only, on all interfaces or all VLANs; that is complete coverage, since every flow enters the device somewhere. The trap is a device that already feeds a collector which keeps interface context and is set up for both directions: add Port-Sight as a second destination on the ingress monitor only. To check by hand, compare a link's Top Talkers rate with the link's own utilisation graph (built from SNMP counters, so independent of NetFlow), or look at the **Flows** column for one long conversation: about 15 over the 15-minute window at a 60-second active timeout, about 30 if it is reported twice.

What each platform needs (use the vendor's documentation for the exact commands; all of them can keep exporting to another collector at the same time):

- **Cisco Catalyst, Flexible NetFlow on IOS-XE.** A record with source and destination address, protocol, source and destination port, input interface, and byte and packet counters. Template timeout **60 seconds**; cache active timeout **60 seconds**, inactive 15. The default 30-minute active timeout means a long flow reports nothing for half an hour, which is useless against a 15-minute window. Apply the monitor inbound on the links toward distribution and floors (or on the SVIs). On a Catalyst 9000 a monitor can be bound to VLANs rather than interfaces, so check both `show running-config | include flow monitor` and `show running-config | section vlan configuration`.
- **Cisco Secure Firewall (FTD, managed by FMC), NSEL.** Add a NetFlow collector in the platform settings pointed at the Port-Sight host and port. Enable **flow-update events every 60 seconds**; without them a long connection reports zero bytes until it ends. Set the **template timeout to 1 minute**; the default is 30 minutes, and NetFlow v9 cannot be decoded until a template has arrived, so after every collector restart the firewall would be unreadable for up to half an hour. In a high-availability pair both members export separately and each needs the setting.
- **Palo Alto (PAN-OS).** A NetFlow server profile pointed at the Port-Sight host and port, assigned to the interfaces you want, with the **active timeout at 1 minute** (the default of 5 is too coarse). Only the standard NetFlow v9 fields are used.

### 7.7 The Flow Collector page

- **Status.** Reachable (or the reason it is not), flows per second, records total, records dropped because they matched no subnet of interest, parse errors, the decoder's state, memory against the container's limit, and uptime. It refreshes every 10 seconds.
- **Exporters.** One row per source address the collector has seen, created automatically the first time it appears. **Name** is free text (type and press Enter or click away); a name is what the Top Talkers exporter picker shows. **Matched switch** is matched automatically by IP against your inventory; for a device that was not matched, click **match** and choose a switch from the list. A match you set is never overwritten. **First seen**, **Last seen**, **Flows/min** and **Records** describe the exporter's own activity. **Templates** is how many NetFlow v9 or IPFIX templates the decoder holds for that address; 0 means nothing from it can be decoded yet. Each row has a delete action; a deleted exporter comes back only when it sends fresh data.
- **Packets arriving, waiting for a template.** Lists addresses whose packets cannot be decoded yet because their template has not arrived (NetFlow v5 and sFlow never wait). An address drops off by itself once a record decodes, typically within a minute or two of the device's template timeout. The usual cause is the firewall template timeout above.
- **Flows have stopped arriving.** See "After every update" in section 7.5.
- **Ignore everywhere.** A **VLAN ids** field (ranges such as `100-110` allowed) and a **CIDRs** list. A subnet named here, by its VLAN id or because it sits inside a listed network, is dropped everywhere: the collector push, the Subnets of interest table, the map hover and every Top Talkers chip on every link. Good first entries are your management VLAN, large wireless or guest ranges, and anything nobody needs in Top Talkers. One entry inside another is allowed here, since it is redundant rather than ambiguous. An editor can also untick a subnet on one link only, in the map editor.
- **Subnets of interest.** Exactly what the collector is tracking, each with its VLAN and where it came from: which map, which link or NetFlow icon, which derivation step, and a `?` for an unconfirmed one. If a subnet is not in this table, no exporter tuning will make it appear in Top Talkers; check Ignore everywhere first.

When the collector is unreachable the Status card names the reason: **dns** (the container is not on Port-Sight's network or not running: `docker compose up -d --force-recreate flow`, or run `./update.sh` once on an installation that predates the collector), **refused** (starting, or crashed: `docker compose logs flow --tail 20`), **timeout** (the backend was too busy to ask within 5 seconds, usually during a large poll; it clears by itself and Top Talkers keeps its last good data), or the error text itself. The troubleshooting guide has the full walk-through under "Collector unreachable".

### 7.8 Exporter shows the Docker gateway address

If an exporter row shows an address of the form `172.x.x.1`, a Docker bridge gateway rather than a real device, Docker's userland proxy rewrote the datagram's source address before it reached the collector. The page shows a warning card naming the address. The fix is a documented, reversible Docker daemon setting that turns the helper off so published ports use the kernel's own address translation. It adds no privilege and does not change which ports are published. Its one cost: restarting the Docker daemon restarts every container on the host once, so choose a moment that tolerates a minute's interruption. Do it before you point exporters at the host if you can.

On the Port-Sight host, as root:

```bash
ls -l /etc/docker/daemon.json
# If the file does not exist, create it:
printf '{\n  "userland-proxy": false\n}\n' > /etc/docker/daemon.json
# If it exists, add "userland-proxy": false to it without removing what is there.
systemctl restart docker
cd /opt/port-sight && docker compose ps     # every line should say Up
ps aux | grep -c '[d]ocker-proxy'            # prints 0 when the helper is gone
```

Within about two minutes of the next flow packet the real exporter address appears as its own row; delete the stale gateway row. If exporters were already streaming when you changed the setting, flows may stop arriving altogether instead, because the kernel's tracking entry for the continuous UDP stream survived the Docker restart. Clear it once with `apt-get install -y conntrack` and then `conntrack -D -p udp --dport 2055` (your `FLOW_PORT`). Deleting zero entries is harmless. To undo the setting later, remove the line and restart Docker the same way.

### 7.9 Link event settings

Port-Sight writes down why a mapped link got busy, with a Top Talkers snapshot taken at that moment, without anyone having a panel open. Two triggers each record an event: a link's utilisation rising into a configured colour band, and a link running well above its own learned hour-of-week normal. **Neither sends an alert, email or notification of any kind.** Link Events is a report to consult, open to every signed-in user (user guide, chapter 15 Link Events).

The **Link Events** card on the **Maps & Links** tab of Settings:

- **Minimum band that records an event**: yellow, orange or red; default **orange**. Only a link entering this band or a higher one records a band-crossed event.
- **Above-normal margin** (default **50%**) and **floor** (default **25% of the link's capacity**): a 5-minute rate must exceed the ceiling of its hour-of-week normal range by the margin and be above the floor before an above-normal event fires. As a share of capacity the floor scales with the link: 2.5 Gb/s on 10G, 250 Mb/s on 1G. A link whose capacity is unknown records neither kind.
- **Retention** (default **365 days**, 30 to 3650): events and their snapshots older than this are deleted nightly.
- The **Display Timezone** (General tab) also sets the hour-of-week slots, so "Friday 8 pm" stays one slot across daylight-saving changes. Changing the zone later re-learns over the following eight weeks; stored history is not rewritten.

What runs underneath:

- **The normal range.** For every tracked interface and direction there are 168 slots (weekday by hour). A nightly job folds the previous two complete days of 5-minute samples into each slot and keeps eight weeks. A slot's normal is the median across those weeks, so one unusual week is included but cannot move the range alone.
- **Four weeks first, no fallback.** Above-normal fires only from a slot with at least four weeks of data; until then the slot is silent. Band-crossed events work from day one. An empty first month of above-normal events is expected.
- **Evaluation never fails a poll.** The map link poller evaluates both triggers after its own work is saved, separately, so a problem here can at worst miss an event.
- **One event per physical link.** The same uplink drawn on several maps is evaluated once and the report lists every map that draws it.
- **Acknowledge and delete are admin actions.** Acknowledged events leave the map hover's 24-hour count; delete is permanent and meant for events known to be junk (a link bound to the wrong interface, for instance). Both are recorded in the audit log.

If no events ever appear: widen the report's date filter, lower the minimum band to yellow for a while to prove the mechanism, and remember above-normal stays silent for an interface's first four weeks. The troubleshooting guide has more under "No link events".

---

## 8. Availability

**Reports > Availability** gives per-device and fleet uptime over a period as a best and worst case, from a fleet-wide uptime heartbeat plus the regular poll. Any signed-in user can read it; the settings and the maintenance actions are admin-only. The user guide's chapter 16 Availability explains the report, the ranges and the two built-in tags; this chapter covers the heartbeat, its cost and the settings.

### 8.1 The heartbeat

- A background job runs every **5 minutes** by default. Each tick does one SNMP read of `sysUpTime` per active, non-archived switch (the same switches the fleet poll targets), with a **3-second timeout, no retries, 25 at a time**. Several hundred switches finish well inside a minute even in the worst case.
- **Nothing is written per check.** Port-Sight keeps one state row per switch and writes a row only when something changes: down, up, or reboot. A stable fleet writes a few rows a day. On the network, a tick is one small UDP request and reply per switch, with no table walks.
- **A single missed heartbeat marks the device down.** There is deliberately no two-misses rule; a 3-second timeout on a healthy switch is rare, and the report presents ranges anyway.
- **The regular poll feeds the same bookkeeping** at its own uptime read, so availability works with the heartbeat off, just every four hours with hours-wide ranges. A poll that read the uptime and failed later (a table walk, the hardware-change check) is not a device outage and is not recorded as one.
- **The 497-day wrap.** The uptime counter wraps after about 497 days, so a long-lived core would suddenly look rebooted. Port-Sight treats a small uptime as a wrap, not a reboot, when the device would have crossed the wrap since the last good check and the new value is where the same boot would put it.
- **History from day one.** The first time a version with availability starts, Port-Sight replays up to 400 days of its own past poll results through the same bookkeeping, once, so the report has real history immediately. Until that and the first heartbeat pass have run, the page says "The first check runs a few minutes after startup; history from past polls appears with it."
- **A device that has never answered has no figures** rather than a bad one: wrong credentials or a wrong address must not drag the fleet down. It is counted under "Never reached", and it is put into maintenance automatically (below).

### 8.2 Availability settings

On **Admin > System > Settings**, tab **Availability**:

- **Heartbeat every** (minutes; default 5, 0 to 60; 0 turns the heartbeat off). A change takes effect at once.
- **Retention** (default 400 days, 30 to 3650): history older than this is deleted by the nightly cleanup. 400 keeps a full year plus margin for annual reporting; the report's longest period is two years.
- **Require a note when marking maintenance** (off by default). When on, marking maintenance (a tick, a window or a past outage) is refused without a note saying what the work was.
- **Additional exclusion tags**: switch tags, beyond the built-in `non-production`, whose devices are left out of the fleet figures. A tag rule (hostname matches `^LAB-`, say) then applies it to new lab gear automatically.

### 8.3 Maintenance and non-production

The two built-in switch tags (section 5.2) work differently:

- **`non-production`** leaves the device out of the fleet figures altogether. It is still checked and still listed, greyed.
- **`maintenance`** keeps the device in the fleet but takes the time it spends in maintenance out of the measured period, along with any downtime inside it. A switch in maintenance for two hours of a month is judged on the other hours.

**Automatic maintenance.** When a switch that has never polled successfully fails a poll, Port-Sight puts the `maintenance` tag on it ("maintenance (auto)"), and takes exactly that tag off at its first successful poll. A newly added switch with a typo in its credentials therefore does not count as down. If you untick the automatic tag, the next failed poll respects that.

### 8.4 Maintenance windows, false alarms and incidents

All of these are admin actions, made from the report or a switch's page, and all are recorded in the audit log.

- **Maintenance windows.** A start time and a duration (up to 30 days), or open-ended until you untick it. A window puts the `maintenance` tag on when it starts and takes it off when it ends. Set one before a code upgrade and the outage inside it is discounted; the device is still checked and listed. A window can be cancelled before it starts, ended early, or struck afterwards (its downtime then counts again).
- **Marking a past outage.** Each counted outage offers two answers: **This was maintenance** (planned or accepted work, such as a building power cut for construction; record what it was in the note) or **False alarm** (the device was up and the check was wrong, labelled "Disregard"). Either takes the time out of the figures and keeps it visible and labelled; nothing is deleted.
- **Incidents.** When three or more switches went down within minutes of each other, the report shows the event once as an incident, and you can mark the whole incident as maintenance or a false alarm in one step, with one note.
- **Notes** record who marked what. Turn on **Require a note** if your reporting needs a reason for every exclusion.

The rule of thumb for what counts: the figure answers "how reliable is the network we run?". Time that was not the network's fault is labelled, not deleted.

### 8.5 The report by email

Port-Sight can send the availability PDF, the same document the report's PDF button produces, worded for people who do not run the network. Mail must be configured first (chapter 11).

- **Once:** the **Email...** button on the report (admins) sends the current period to the addresses you type.
- **On a schedule:** Settings, tab **Email**, card **Availability report by email**. **Send the availability report by email** (off by default), **Recipients**, **Covering** (previous quarter by default, or previous month, previous week, last 30 days), **Send** (quarterly by default, monthly or weekly), **Day** and **Hour** (in the display timezone). A weekly report set to Monday is sent on Monday (before 2.20.2 it was sent on Tuesday). The card shows when it last sent and the last error, if any.

### 8.6 When availability looks wrong

- **A device shows down but it is up.** Availability measures reachability from the Port-Sight server with a single 3-second SNMP request and no retries. A firewall or ACL that rate-limits UDP 161 shows here first, as a device that flaps a few times a day with no reboot. A slow control plane can take longer than 3 seconds; the heartbeat does not retry, so that device's figure understates even while the interface poll, with its longer timeout, succeeds. Changed credentials keep it down until Port-Sight has the new ones.
- **A wide range, hours between best and worst.** The only checks around that outage were four-hourly polls: the heartbeat was off, the outage predates it (replayed history), or Port-Sight itself was stopped across the gap.
- **Polls fail with "Config error" after a restore onto a new server.** The stored SNMP credentials cannot be decrypted with this server's key (section 1.8). That is a fault of the installation, not of the devices: no downtime is recorded for those switches, so the report does not show the fleet as down. Restore the original key, or enter the credentials again.

The troubleshooting guide has both under "A device shows down on Reports > Availability but it is up" and "Availability shows a wide range".

---

## 9. Outages

**Reports > Outages** is a record of what happened, written by people: each outage has a code, a severity, a primary service, sites, a cause, its timing (start, detected, work began, end), the impact, follow-ups, the devices involved and attachments. The user guide's chapter 17 Outages covers logging and reading them; this chapter covers the settings and the rule the feature is built on.

### 9.1 The outage rule

**Availability and outages measure different things and never feed each other.** Nothing in Port-Sight creates or suggests an outage from what it observes, and nothing about an outage changes an availability figure. The only bridge is an opt-in list inside the outage form that offers what Port-Sight observed in the outage's window (devices that went down, came back or rebooted, hardware changes, link events) as evidence; nothing in it is ticked for you. Observations are not a verdict.

An outage's short code (OUT-nnn) is never reused. Times are entered and shown in the display timezone.

### 9.2 Outage settings

On **Admin > System > Settings**, tab **Outages** (each control saves as you change it, except the lists):

- **Who may log and edit outages**: **Admins only** (default) or **All users**. Deleting an outage is always admin-only. Every create, edit and delete is recorded in the audit log.
- **Calendar week starts on** (Sunday by default).
- **Largest attachment (MB)** per file (default 20, 1 to 200).
- **Services** (up to 50; a starter list such as Voice, Data / WAN, Internet, Firewall, Wireless, DNS / DHCP is provided) and **Sites / departments** (up to 200, empty at first). Each outage has one primary service. A name may not repeat within a list. **Save lists** saves both.

### 9.3 Attachments and cleanup

- Attachments are stored **in the database**, so a backup carries them, and they count towards the database's size. Up to 20 per outage.
- Files are allowed by their content, not their name: PDF, Word, Excel, CSV, plain text, Markdown, PNG, JPEG and GIF. Anything else is refused, whatever it is called.
- The Health tab on the System page shows "Outage attachments: N files, X MB".
- **Remove attachments from outages older than N months** (default 24): **Preview** shows how many outages, files and bytes would go; **Remove** runs only after a preview and a confirmation. It never touches an ongoing outage, writes an entry into each affected outage's update log, and writes one audit entry. There is no scheduled cleanup; it is always a deliberate admin step.

---

## 10. The assistant

The assistant is a chat panel that answers in plain words from your data and the guides, on a model endpoint and API key that you configure. It reads; it cannot change anything. The user guide's chapter 18 The assistant covers using it; this chapter covers the settings, what its data tool can see, and what leaves your network.

### 10.1 Assistant settings

On **Admin > System > Settings**, tab **Assistant** (it has its own **Save assistant settings** button):

- **Enable the assistant** (off by default).
- **Provider**: **Anthropic**, or any **OpenAI-compatible** endpoint (Azure OpenAI, Ollama, vLLM and similar).
- **Base URL** (`https://api.anthropic.com` for Anthropic; for an OpenAI-compatible endpoint, the base address it documents) and **Model** (the model name the endpoint expects; for Anthropic it defaults to `claude-sonnet-5-5`).
- **API key**: write-only. It is stored encrypted, never returned and never shown again; **Clear** removes it.
- **Open to all users** (off by default: admins only). The data tool stays admin-only regardless.
- **Keep conversations (days)** (default 30). Conversations are per user; a nightly job removes older ones.
- **Max tokens per answer** (default 2048, 256 to 32768).

**Test** sends one short request with the saved settings and reports the result.

### 10.2 What the data tool can see

Admins can ask questions the built-in tools do not cover ("which switches are still on SNMPv2?"). The assistant answers them with a read-only query over a **copy** of Port-Sight's data:

- The copy is rebuilt at every start and after every restore from the application's own data definitions, **minus every secret**: SNMP credentials, API keys, password hashes, LDAP, SAML and SSO secrets, mail and SFTP passwords, and licence material. Switches keep their SNMP version and port only, never community strings, SNMPv3 usernames or protocols. Users keep only their username, role, whether they are active, where the account came from, when it was created and their last sign-in. The settings, the licence, the LDAP, SAML and Catalyst Center configurations, SSH host keys and the assistant's own conversations are not in the copy at all.
- A query is one read statement, checked before it runs, executed in a read-only transaction with a 5-second limit and a 500-row cap. The database itself enforces the fence: the statement runs under a dedicated role, `portsight_assistant_ro`, which can read the assistant's views and nothing else in the database. The check before the run only filters the obvious; the role is what makes a mistake in it harmless.
- Creating that role needs a database user that may create roles. On some managed PostgreSQL services the application's user may not. The data tool then reports itself unavailable ("The data tool is unavailable: ...") and the message gives the reason and the one statement a database administrator can run to create the role; it never runs unfenced. Everything else in the assistant keeps working.
- A result row larger than 512 kB is left out, and the answer carries a note such as "1 row left out: larger than 512 kB", which the assistant passes on. A result whose rows add up to more than about 8 MB is cut short, like one that passes 500 rows.
- The query is shown with the answer, and the result can be downloaded as CSV or PDF. Up to 100 rows go to the model so it can answer in words; the full result is only in the download.

### 10.3 What leaves your network

Only what the assistant sends to the model endpoint you configured, under your key: the question, the results of the tools it uses to answer, and, for admins, up to 100 rows of a data query. **Nothing is sent to Port-Sight.** Tool calls are logged by name only, never with their content. With a self-hosted OpenAI-compatible endpoint (Ollama, vLLM), nothing leaves your network at all.

The assistant resolves names and addresses with the Port-Sight host's own resolver (2-second lookups, cached for ten minutes) inside its tools. Lookups run on eight resolver slots of their own. When all eight are still held by earlier lookups to a slow DNS server, a new lookup answers "resolver busy" at once instead of waiting; that answer is not cached, so asking again later works.

### 10.4 Diagnosis and the bug report

- "Why is switch X red?" runs the built-in diagnosis rules (credentials refused, timeouts, maintenance windows, a pending hardware change, heartbeat gaps, the collector's state, the licence, an available update, a stalled background job, SNMPv2 in use, and the host rules described in section 12.5) and answers with what it found and what to do next.
- "Send a bug report" drafts an email to support with the last exchange and attaches the redacted support bundle (section 12.5). It is sent only when you click **Send**, through the mail settings, with you copied if you are an administrator. Without mail configured you can download the bundle and open the draft in your own mail client. Only an administrator can download the bundle: **Download bundle** is hidden for everyone else, and the download is refused with "Only an administrator can download the support bundle." A report sent by someone who is not an administrator goes to the support address only, with no copy to the sender, because the archive holds logs and configuration. A description with line breaks is accepted; the subject uses its first non-empty line, up to 60 characters.

---

## 11. Email

Port-Sight sends mail through one mail server, configured once and used by every feature that sends mail.

### 11.1 Mail server settings

On **Admin > System > Settings**, tab **Email**, card **Email**:

- **Mail server** (host name or address; empty means mail is off) and **Port** (default 587).
- **Security**: **STARTTLS** (port 587, the usual choice), **SSL/TLS** (port 465) or **None** (port 25, an internal relay only).
- **Username** and **Password**, if the server needs them. The password is write-only: stored encrypted, never returned, never shown again; **Clear** removes it.
- **From address**.

Save the settings, then use **Send a test to** with your own address. The test uses the saved settings and reports the server's own reason when it refuses ("authentication failed", "relay denied" and so on), never the password.

If your mail service needs an app password or an allow-listed sending host, arrange that with whoever runs it; Port-Sight only speaks standard SMTP.

### 11.2 What uses it

- The availability report, sent once from the report or on a schedule (section 8.5).
- The assistant's bug report (section 10.4).
- **Send to support** for support archives, from the web interface or `collect-logs --send` (sections 1.9 and 12.5).
- The test message.

Until a mail server is set, those actions are disabled and say so. Saved reports and link events never send mail: Port-Sight has no alerting by design.

---

## 12. System

**Admin > System > Health & Updates** shows the state of the installation and offers updates, the database connection and support bundles. Its tabs are **Database**, **Health** and **Updates**.

### 12.1 The Health tab

- **Database:** total size, outage attachments (files and size), connection pool size and connections in use.
- **Table Row Counts:** switches, interfaces, poll snapshots, poll runs, audit entries, users, map and interface samples, the normal-range profile, link events, availability events and maintenance windows. A count that keeps growing tells you which retention setting to look at.
- **Backup Storage:** how many backup files exist, their total size and the age of the newest, marked **stale** when it is older than the Backups page's warning setting (section 1.6).
- **Disk:** used and free space on the Docker host, with a bar. It turns amber below 20% free; below 10% free (or 5 GB) administrators also see a red banner on every page. Run `./update.sh` or `docker image prune -af` to reclaim old images.
- **Support:** the **Create support bundle** button and the support archives list (section 12.5).
- **Flow Collector:** reachable or not, flows per second, exporters seen and subnets of interest, with a link to the Flow Collector page.

### 12.2 The database connection

The **Database** tab shows the connection the backend uses (with the password masked) and, on a source installation, lets you point it at another PostgreSQL server: **New Database URL**, then **Test & Save**. Port-Sight tests the connection first, asks you to confirm ("Pointing at the wrong database means all data appears gone until this is corrected"), and writes the new address into `.env`. It takes effect at the next restart. Most installations never touch this: the bundled database container is the supported default. **On a Docker installation (2.20.5)** the tab is read-only: under a **Docker install** heading it shows the host, port, database and user (never the password), there is no **Test & Save**, and a save request is refused with a message that the setting lives on the host. The card says: "This install runs in Docker, so the database is set on the server, not here. The built-in database takes its user, password and name from POSTGRES_USER, POSTGRES_PASSWORD and POSTGRES_DB in the .env file next to docker-compose.yml. To use a different database server, change the DATABASE_URL line of the backend service in docker-compose.yml. Then run docker compose up -d." **Test current connection** opens a connection to the database the backend is using now and answers "Connected.", "Connection test failed: <error class>" or "Connection test timed out after 10 seconds". A source installation, where a writable `.env` sits beside the application, is unchanged.

### 12.3 Update check

Port-Sight checks for a newer release on its channel (stable or beta) by fetching a small file from the public releases repository; nothing about your installation is sent. The result is cached for an hour.

- Administrators see a banner at the top of every page when a newer version exists, with **View Details**; dismissing it lasts until the page is reloaded.
- The **Updates** tab shows the current and latest versions, when it last checked, the release notes, and **Check Now**.
- If the server has no internet access, the tab says it cannot reach the releases server. Nothing else is affected.

Port-Sight never updates itself. Run `./update.sh` (section 1.3) when you are ready, or pin a version (section 1.4) to stay where you are.

### 12.4 Banners for administrators

Administrators may see these across the top of every page, each with what to do:

- **A newer version is available** (section 12.3).
- **No database backup for N or more days** (section 1.6).
- **Disk space low** (section 12.1).
- **N switches have pending hardware changes** (section 3.6).
- **E911 location data changed since last export** (section 6.4).
- **Licence** warnings (chapter 13).
- **Clock skew:** the server's clock and your browser's differ by more than a minute. Timestamps, availability ranges and certificate checks all depend on a correct clock. On the host, `timedatectl` shows whether time is synchronised. The deployment guide's "Server time" section has the fix, including the Hyper-V clock source: a virtual machine migrated from VMware comes up on the `tsc` clock source, which Hyper-V does not keep stable; use `hyperv_clocksource_tsc_page`, pin it on the kernel command line, and run chrony against the same NTP source the switches use.

### 12.5 Support bundles and archives

When you need help, send support a bundle: it carries what support needs to answer quickly, with everything identifying removed.

**Create support bundle** (on the Health tab and on **Admin > System > Help**) downloads a small zip to your browser. It contains a README saying what is inside and what was redacted, a manifest (versions, installation ID, a licence summary without the key), the Health figures plus memory, uptime and background-job status, non-secret settings and row counts, the last 10 poll runs (counts and timings only), switch, collector and scheduler state, the diagnosis findings, the host facts last handed over by the daily job (with their age), and the last 1,000 backend log lines.

**Redaction.** Before the zip is built, switch names, serial numbers, locations, IP addresses, MAC addresses, host names and email addresses are replaced with consistent placeholders (`switch-1`, `ip-1`, `user-1@example.invalid`, and so on): the same placeholder stands for the same value throughout, and the original never appears. Anything that looks like a password, secret, token, community string or authorization value becomes `[redacted]`. The bundle contains no credentials, and you can open it and read every file before sending it. Each bundle is recorded in the audit log. (2.20.5) One redactor covers every part of an archive, including the host logs that `collect-logs` and the web interface combine with the application's bundle; the host part no longer has a smaller set of rules. It knows the names of the fleet's switches (archived ones included), their serial numbers (switch rows, stack members, the hardware inventory and the asset registry), their locations and the local Port-Sight user names (which become `user-1`, `user-2`, and so on). IPv6 addresses, with or without a zone, are replaced like IPv4 ones. These secret shapes keep their key and lose their value, which becomes `[redacted]`: `password`, `passwd`, `secret`, `token`, `api_key` (also `api-key` and `apikey`), `community` and `passphrase` followed by `=` (plain or quoted); the same words as JSON keys (`"password": "..."`); an `Authorization` header value, with or without a `Bearer`, `Basic`, `Token` or `Digest` scheme; a bare `Bearer <token>`; and the password inside a web address (`scheme://user:password@host`).

**Support archives** (the list under the Support card) keeps every bundle made here and every archive made by `collect-logs` while the backend was running: the 20 newest, up to 50 MB each. Each shows when it was made, its size and whether it was sent, with **Download**, **Send to support** (disabled until mail is configured; it takes an optional reply-to address, which is copied, and a note), **Delete**, and **Delete all**. These copies stay until you delete them or newer ones push them out; the 14-day cleanup applies only to the files `collect-logs` leaves in the installation folder.

**Host rules.** The archive's host facts feed six diagnosis rules: one address on two interfaces, several default routes, a default route whose gateway does not answer, the `tsc` clock source under Hyper-V, time not synchronised, and IP forwarding off. Each names the fix and the guide section. They exist because a host that answers SSH and ping but not the browser is almost always one of these.

**Email support.** Mail to support@port-sight.com is read first by Port-Sight's own support assistant, which drafts a reply that a person reviews before anything is sent. Attaching the bundle or archive gets the fastest answer, because it is read with the same diagnosis rules the product ships.

### 12.6 The Help page

**Admin > System > Help** collects the commands an administrator needs on the server, for Linux and macOS or Windows: contacting support (with the support bundle button), finding the installation folder, checking status, starting, stopping and restarting, updating, viewing logs, checking the running version, the database, enabling HTTPS, disaster recovery, and uninstalling.

### 12.7 Slow pages and the responsiveness log lines

Port-Sight serves the web interface and runs every poller in one process, so a busy background job can make pages slow. From 2.20.5 the backend measures this and writes log lines; the figures are kept in memory only and nothing is stored in the database. The four line formats are:

```
WARNING Slow request: GET /switches/{switch_id} status=200 took 3.41s loop_lag_max=1.20s jobs=map_link_poll,availability_heartbeat
WARNING Slow request log suppressed: 7 more in the last minute
WARNING Event loop lag: 1.35s late; jobs running: map_link_poll
INFO    Responsiveness last hour: requests=812 slow=3 loop_lag_max=1.35s lag_minutes_over_1s=2 jobs: map_link_poll runs=12 longest=41.2s
```

- **Slow request** is written for a request that took more than 2 seconds. It gives the method, the route template (`{switch_id}` stands for any switch), the HTTP status, `took` (the whole time), `loop_lag_max` (the worst delay of the server's event loop measured while the request ran) and `jobs` (the background jobs that were running at some point during it, or `none`). A path that matches no route is logged as `<unmatched>`.
- **Slow request log suppressed** says how many further slow requests were left out of the log in the previous minute. At most 20 slow-request lines are written per minute.
- **Event loop lag** means a timer that should fire every 0.1 second fired that many seconds late: nothing else could run meanwhile. It is written when the delay passes 1 second, at most once every 10 seconds, with the jobs running at that moment (or `none`).
- **Responsiveness last hour** is written once an hour when there was traffic or a job: `requests` served, `slow` requests, the worst `loop_lag_max`, `lag_minutes_over_1s` (minutes of that hour in which the delay passed 1 second), then each job that ran with its `runs` and its `longest` run in seconds, separated by semicolons, or `jobs: none`.

To list them on the server: `docker compose logs backend | grep -E "Slow request|Event loop lag|Responsiveness last hour"`.

The job names that can appear are `campus_poll` (the interface poll), `hardware_poll`, `host_tracking_poll`, `map_link_poll`, `selected_switches_poll`, `availability_heartbeat`, `availability_startup`, `availability_email`, `maintenance_windows`, `saved_reports_refresh`, `snapshot_cleanup`, `flow_push_subnets`, `link_events_nightly`, `capacity_trends_rollup`, `capacity_trends_catch_up`, `scheduled_backup` and `license_phone_home`. When many slow requests name the same job, that job is what keeps the server busy. Only the route template is ever logged: never an address, a query string, a header, a request body or a credential. The support bundle carries the last 1,000 backend log lines, so it carries these lines too.

---

## 13. Licence

### 13.1 The trial

A new installation starts a **30-day trial** for up to **10 switches**, with every feature. The trial starts when the database is first created.

### 13.2 Activation

**Admin > System > License** shows the licence's status, type, expiry date, switch limit and the **Installation ID**, which identifies this installation and is what a licence is bound to.

- **Activation code** (the usual way): after purchase you receive a code by email. Paste it on the **Activation Code** tab and click **Activate**. Port-Sight sends the code and the installation ID to the licence server, receives the signed licence and applies it at once.
- **Licence key, manual** (for a server without internet access): paste the licence key you were given on the **License Key (manual)** tab. Ask support for the key, quoting your installation ID.

A licence is signed and checked on every status request; it cannot be edited, and it works only on the installation it was issued for. After a disaster recovery onto a new server, the License page offers to reconcile the installation ID. The licence history on the same page keeps earlier licences. **Delete** is offered on inactive records only, and asks first: the **Delete License Record** box names the record and says it cannot be undone.

### 13.3 The switch limit

The licence sets how many active, non-archived switches you may monitor. At the limit, adding switches is refused ("Device limit reached"). Putting a deactivated switch back into polling counts the same way, from **Edit** or **Edit selected**, and a bulk edit that would exceed the limit is refused as a whole (section 3.4). If a licence with a lower limit is applied, the newest switches beyond it are taken out of polling and marked as deactivated by the licence; when the limit rises again, exactly those switches are turned back on. Archiving a switch (section 3.5) frees its place.

### 13.4 Expiry

From 30 days before expiry a yellow banner says the licence (or trial) expires in N days and that polling will stop. At expiry, with no grace period:

- scheduled interface and hardware polls stop, and the poll buttons are disabled;
- adding a switch, putting a deactivated one back into polling, and restoring backups are refused;
- everything already collected stays readable, and settings can still be changed.

Apply a new licence and polling resumes at the next scheduled poll, or at once with **Poll All Now**.

A licence that the issuer revoked (after its grace period) shows a red banner saying polling is disabled and data is read-only. A licence issued for online validation that could not be confirmed with the licence server for longer than its grace period shows a yellow banner telling you to check the server's connection or activate offline. Both banners link to the License page.

**Replacing a licence.** A licence you apply in place of the current one starts as not yet validated and, when it is issued for online validation, is checked with the licence server within a few seconds instead of at the next twice-daily check. It does not inherit the old licence's state, so a replacement for a revoked licence is not shown as revoked. The same licence cannot be stored again: the page refuses it with "License <id> has already been uploaded", so a re-upload cannot be used to clear a revocation. The banners read "This license has been revoked. Contact your vendor." and "Unable to confirm this license with the licensing server for N days (grace M). Restore outbound access to the licensing server, or contact your vendor for an offline license."

### 13.5 What the licence contacts

- **Activation** contacts the licence server once, with the activation code and the installation ID.
- **Licences issued for online validation** are re-checked with the licence server twice a day and shortly after start, sending the licence ID and installation ID. If the server cannot be reached, the licence keeps working for a grace period (30 days by default); a licence revoked by the issuer stops after a short grace (7 days by default). **Re-check license now** runs the check at once.
- A licence for offline use never contacts anything.

The only other outbound request Port-Sight makes on its own is the update check (section 12.3). The assistant and Catalyst Center contact only the endpoints you configure.

### 13.6 Moving the licence to a new server

A licence is bound to the installation ID, which lives with the installation. When you rebuild on a new server and restore a backup (section 1.7), the restored licence names the old installation ID and the License page reports a mismatch. If this is a genuine disaster recovery, use the reconcile button on the License page: it updates the database to this installation, and the action is recorded in the audit log. If the old server will keep running, ask support for a licence for the new one instead.

---

## 14. Audit log

**Admin > Access > Audit Log** is the record of who changed what. Every administrative action and every security-relevant event writes an entry.

### 14.1 What an entry holds

| Column | Meaning |
|---|---|
| Time | When it happened |
| Action | What was done, as a short name such as `switch.create`, `user.delete` or `backup_push` |
| User | Who did it (the username is kept even if the account is later deleted) |
| Resource | What it was done to: a type and an identifier |
| Details | The particulars, such as the fields changed or the IDs affected; never a password or other secret |
| IP | The address the request came from |

### 14.2 What is recorded

Among others: sign-ins and failed sign-ins (local, LDAP and SAML, including `saml_auth_failed` and `saml_access_denied`); password changes; users created, changed and deleted; API keys created, changed, deleted, used and refused (section 2.9); switches added, edited, archived and deleted (one entry per switch for a bulk edit); hardware-change answers; fleet polls started by hand; settings changes and mail tests; LDAP and SAML configurations created, changed, tested and deleted; licence reconciliation; scheduled backups, SFTP pushes, SFTP tests and host key resets; SSH terminals opened and closed, and SSH host key resets; support bundles made, and support archives downloaded, sent and deleted; maintenance windows and availability exclusions; availability reports emailed; link events acknowledged or deleted; flow exporters renamed or deleted; outages created, edited and deleted, their updates and attachments, attachment cleanups and outage settings; assistant settings and bug reports; and tags kept off a port or switch.

### 14.3 Finding entries

Filter by **action** (a list of the actions that occur) and by **user** (part of a username), and page through the results, newest first. Use it to answer "who changed this switch's credentials?", to investigate an incident, or to show an auditor that changes are attributable.

### 14.4 Keeping entries

There is no retention setting and no delete: entries are kept for the life of the database, and the application offers no way to edit or remove one. The log travels with backups. It grows slowly (the Health tab's row counts show how far), and writing an audit entry never blocks the action it records.

---

## 15. Asset registry and end-of-life

### 15.1 The asset registry

**Admin > Organize > Asset Registry** ties your organisation's asset tags to hardware by serial number, so Port-Sight's inventory can be reconciled with your asset system.

- One row per serial number, with an **asset tag** and **notes**. Port-Sight fills the list from what it polls: stack members first, then chassis and modules from the hardware inventory, then the switch's own serial.
- **Edit** a tag in place, or work in bulk: **Export CSV** (switch name and IP, location, slot, component type, model, serial number, asset tag, notes), fill in the asset tags in a spreadsheet, and **Import CSV**. The import needs `serial_number` and reads `asset_tag` and `notes`; it updates tags and notes only and never creates or removes hardware. A malformed file is refused as a whole and nothing is imported. The page shows one message naming the lines, for example "Nothing was imported. line 7 has 5 columns, the header has 4; line 12 has a serial_number or asset_tag longer than 128 characters. Quote any field that contains a comma." (up to 10 lines are named, then "(and N more)"). The other refusals are "CSV must be UTF-8 encoded", "The CSV file is empty", "CSV must have a 'serial_number' column", "CSV header repeats a column name: ..." and "This does not look like a CSV file: ...". A blank line and a row with no serial number are skipped; when a serial number repeats, the last row wins.
- Any user can see and export the registry; changing it is admin-only.

A switch also has its own **Asset Tag** on Switch Management (set when adding it, or edited in place in the list). When a hardware change is acknowledged as an RMA or purged (section 3.6), the old tag is kept as the switch's previous asset tag; **Keep the data, retire what is gone** keeps it as it is.

### 15.2 End-of-life tracking

**Admin > Network > End of Life** records vendor end-of-sale and end-of-life dates per switch model.

- The model list builds itself from the models Port-Sight has polled, with how many chassis of each you run. **Missing EoL** filters to models with no dates yet, and each model has a search link to look up the vendor's notice.
- For each model enter **End of Sale**, **End of Life** and **Notes**, or tick **No EoL** for a model that is still supported (it sets the end of life five years ahead and locks the date).
- A model is **EoL** once its end-of-life date has passed and **EoL Soon** within 365 days of it.
- The page's summary gives the share of the fleet past end of life and the share reaching it within 12 months.
- The badges appear on Switch Management (with EoL and EoL Soon filters and a CSV column), Hardware Assets, Fleet Overview, the switch inventory and the Report Builder.

Every signed-in user can read end-of-life dates and see the badges (the badges and the Fleet Overview and Hardware Assets pages read `GET /eol`); only administrators can edit them, on the page and through the API.

---

## 16. Security notes

### 16.1 What Port-Sight does and does not do to your network

Port-Sight only reads. It polls switches with SNMP read access and never writes to them; the only interactive access is the SSH terminal (section 4.5), which uses each person's own credentials. It sends no alerts, pushes no configuration and opens no inbound connections to your switches.

### 16.2 Secrets at rest

- Every stored secret is encrypted with the installation's key (section 1.8): SNMP communities and passwords, the LDAP bind password, the SAML service provider key, the mail password, the SFTP password or key, the Catalyst Center service account password and the assistant's API key.
- User passwords are stored as bcrypt hashes, never in a recoverable form.
- The `.env` file holds the encryption key, the token signing key and the database password. On Linux and macOS the installer, the updater and the daily maintenance job set it to mode 600 (readable by its owner only); on Windows, from 2.20.5, the installer and `update.ps1` restrict it to the current user. Back it up apart from the server, and never put it in version control.

### 16.3 What the API never returns

No secret ever comes back out: the API and every page show only whether a secret is set, and an edit form leaves a stored secret unchanged unless you type a new one. Secrets never appear in logs, audit entries, error messages, support bundles or the assistant's data tool. There is deliberately no "show password" button anywhere. An API key (section 2.9) is shown once, when it is created; after that only its first characters are shown.

### 16.4 Network exposure

- Only the web server's HTTP and HTTPS ports are published to the network. The backend and the database are reachable only inside the Docker network.
- The flow collector's UDP port receives flow records; it has no login and answers nothing.
- Outbound, Port-Sight needs SNMP (UDP 161) and, for the terminal, SSH (TCP 22) to your switches. On its own it contacts only the public releases repository for the update check and, for licences that validate online, the licence server. Everything else (the assistant's model endpoint, Catalyst Center, your mail server, your SFTP server, your directory and identity provider) is a destination you configure.

### 16.5 HTTPS and certificates

Enable HTTPS by placing `cert.pem` (the server certificate followed by the intermediate chain) and `key.pem` in `certs/` and running `docker compose up -d`; the deployment guide's "Enabling HTTPS" section has the steps, and "Renewing a certificate" the renewal procedure.

- Port-Sight never reads the certificate itself, so **it cannot warn you that one is about to expire**. Put the expiry date in your own calendar or monitoring.
- An expired certificate is not an outage: the site still serves and browsers warn. Renew calmly.
- The **subject alternative name** is the field browsers check; a renewal request that omits it produces a certificate every modern browser rejects.
- Serve the full chain. Browsers often hide a missing intermediate; command-line tools and integrations do not.
- Public certificate lifetimes are shrinking toward 47 days. Plan for ACME automation: any client that can write the two files and run `docker compose restart frontend` works, with no change to Port-Sight.
- A certificate pair that nginx cannot use (the key does not match the certificate, the key has a passphrase, a file is not PEM) no longer makes the web container restart in a loop. It logs `HTTPS is OFF: ...` with the reason (`docker compose logs frontend`) and serves plain HTTP until you replace the files and restart the container.
- Browsers are told to remember HTTPS for one year (the HSTS header). `HSTS_MAX_AGE=0` in `.env` turns the header off, but a browser that already stored the rule keeps it until it expires. The HTTP-to-HTTPS redirect keeps your `HTTPS_PORT`. Port-Sight also sends `X-Content-Type-Options: nosniff`, `X-Frame-Options: SAMEORIGIN` and `Referrer-Policy: same-origin`.
- Behind your own reverse proxy, set `TRUSTED_PROXY_CIDRS` so the lockout and the audit log see real client addresses (section 2.8).

### 16.6 Sign-in security

Passwords must be at least 12 characters; repeated failures from one address are blocked for 15 minutes; a password reset by an admin signs the user out everywhere; SAML sign-in must start from Port-Sight; and directory and SSO admin rights are re-applied at each sign-in (chapter 2).

### 16.7 What support receives

Support bundles and `collect-logs` archives (sections 1.9 and 12.5) are redacted before they are written: names, serials, locations, addresses and email addresses become placeholders, and secrets become `[redacted]`. `.env` values are never collected, only the setting names. You can open every file before sending, and nothing is sent unless you send it. Host logs in the combined archive are redacted with the same fleet names, serials, locations and local user names, and IPv6 addresses are replaced like IPv4 ones.


### 16.8 Security updates

Security fixes arrive with ordinary updates (section 1.3); there is no separate channel. From 2.20.6:

- Every release image is built with the operating system security fixes that are available on the day it is built.
- A release is not published while a library it pins has a known vulnerability. The only exception is a vulnerability that is recorded with the reason it cannot be reached in Port-Sight and a date by which it is reviewed again.
- The published images and the pinned libraries are checked again every day (every week before 2.20.9). A fix that appears between releases leads to a new release, and the update check (section 12.3) shows it.
- From 2.20.7 the flow collector's decoder is compiled during the release build with a current Go toolchain, so fixes to the Go standard library reach it with an ordinary update.
- The database image (`postgres:16-alpine`) is published by the PostgreSQL project, not by us. `./update.sh` pulls its current build together with the Port-Sight images.
- From 2.20.9 the release build runs only code that was reviewed: every GitHub Action it uses is named by commit hash, and every base image the Port-Sight images are built on is named by digest. A daily check reports a base image that has fallen more than 30 days behind.

To receive security fixes, update. An install that is never updated keeps the operating system packages of the day its images were built.

### 16.9 Reporting a vulnerability

Send a security problem to **support@kabinlabs.com** with a subject that starts with `Security`: the version, what you found and how to reproduce it. Do not send passwords, keys or your `.env` file.

A confirmed problem is fixed in a release within 7 days when it is critical (CVSS 9.0 or higher) and within 30 days when it is high (CVSS 7.0 to 8.9), counted from the day it is confirmed to affect Port-Sight. Fixes are published as a new release only, so the way to receive one is to update. The full policy is published with every release at `https://github.com/shunsing22/port-sight-releases/blob/main/SECURITY.md`.

### 16.10 What the containers run as

From 2.20.9 the application no longer runs as root inside its containers.

| Container | What runs as |
|---|---|
| backend | The application runs as the unprivileged user `portsight` (uid 10001), with no Linux capabilities and unable to gain any. |
| flow | The collector and its decoder run as `portsight` (uid 10001). |
| frontend | nginx's master process is root, because it reads the certificate key and opens ports 80 and 443. The worker processes, which handle every request, run as the unprivileged user `nginx`. |
| db | The PostgreSQL project's image: it starts as root and runs the database as the user `postgres`. |

What you will notice after updating to 2.20.9:

- The backend container starts as root for a moment, makes the backup volume belong to `portsight`, and then starts the application as that user. On the first start after the update the backend log has one line, `[entrypoint] Backup folder ownership moved to portsight`. Existing backups, the log file and the installation id are kept and stay usable. Nothing needs to be done by hand, whichever way you update.
- Files in the backup volume now belong to uid 10001. If you mounted a host folder in place of the `backups` volume, the files in that folder change owner on the host too; read them as root.
- `docker compose exec backend ...` still gives you a root shell, as before. To run a command as the application does, add `-u portsight`.
- Going back to an older release works: it runs as root and can read everything.
- If the log has `[entrypoint] WARNING: could not change the owner of ...`, the backup folder is on storage that refuses the change (a read-only mount, or a network share that maps root to another user). Backups and the log file then fail to write. Make the folder writable by uid 10001 on that storage.

---

## Glossary of admin terms

- **authPriv**: the SNMPv3 security level with both authentication and encryption. The only SNMPv3 level Port-Sight uses.
- **Base MAC**: a switch's own chassis MAC address, read by the hardware poll. The E911 export carries it.
- **Channel**: stable or beta; which releases an installation follows and is told about.
- **conntrack**: the Linux kernel's connection tracking table. A stale UDP entry in it can keep flow records going to an old container address after an update.
- **Display timezone**: the zone, set on the General tab of Settings, in which Port-Sight shows times and runs the host tracking poll, backups, the availability email and the hour-of-week profile. The interface poll and the saved-report refresh follow it too.
- **Encryption key**: `CREDENTIAL_ENCRYPTION_KEY` in `.env`, which encrypts every stored secret. A backup does not carry it.
- **Exporter**: a device that sends flow records (NetFlow, IPFIX or sFlow) to the flow collector.
- **Hardware-change banner**: the prompt that pauses a switch's polling after two polls agree its chassis or stack serials changed, and asks how to proceed.
- **Heartbeat**: the availability job's uptime read of every switch, every 5 minutes by default.
- **Ignore everywhere**: the fleet-wide list on the Flow Collector page of VLANs and networks never watched for Top Talkers.
- **Installation ID**: the identifier a licence is bound to, shown on the License page.
- **Kept off**: the marker recorded when you remove a tag that a rule or Port-Sight assigned, so it is not put back.
- **Maintenance window**: a recorded span during which a switch's downtime does not count against availability.
- **MAC table coverage**: how many switches let the host tracking poll read their per-VLAN MAC tables.
- **Phantom port**: an interface a switch reports for an empty module slot; the poller tags it `exclude`.
- **Reserved tag**: one of the five tags created with the application (`uplink`, `exclude`, `admin-down`, `maintenance`, `non-production`) that cannot be renamed or deleted.
- **Retired interface**: an interface two successive polls no longer saw; kept with its history, left out of current counts.
- **Site tag**: a switch tag with the category Site, used to scope reports and rules to one site.
- **Support archive**: a support bundle, or a `collect-logs` archive with host facts and container logs, kept under Support archives.
- **Support bundle**: the redacted zip of versions, health, settings, recent polls, diagnosis findings and logs that support asks for.
- **Userland proxy**: a Docker helper that can rewrite incoming UDP source addresses to the Docker gateway; turning it off lets the flow collector see real exporter addresses.
- **Write role**: the outage setting that decides whether only admins or all users may log and edit outages.
