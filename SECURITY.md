# Port-Sight Security Policy

**Effective date:** December 11, 2026

This policy says how to report a security problem in Port-Sight to **KABIN Labs LLC**, how quickly a confirmed problem is fixed, and how the fix reaches your installation.

## Reporting a vulnerability

Send it to **support@kabinlabs.com** with a subject that starts with `Security`.

Please include:

- the Port-Sight version (Admin > System, or the About page);
- what you found and what an attacker could do with it;
- the steps to reproduce it, or a proof of concept.

Please do not include passwords, keys, your `.env` file or an unredacted database backup. If we need more from your installation we will ask for a redacted support bundle (admin guide, section 12.5).

Please do not open a public issue for a security problem, and test only against installations you are responsible for.

## How quickly a confirmed problem is fixed

Severity is the CVSS base score of the problem as it applies to Port-Sight as shipped.

| Severity | CVSS base score | A release with the fix is published within |
|---|---|---|
| Critical | 9.0 to 10.0 | 7 days |
| High | 7.0 to 8.9 | 30 days |
| Medium and low | below 7.0 | a following regular release |

The time runs from the day we confirm that the problem affects Port-Sight. The same targets apply to a vulnerability published in a library or base image that Port-Sight ships.

A vulnerability in a shipped library that Port-Sight cannot reach is not fixed on these targets. It is recorded with the reason it cannot be reached and a date by which it is reviewed again, and it is fixed when the library can be replaced.

KABIN Labs does not pay for vulnerability reports.

## Supported versions

Fixes are published as a new release. There are no patches for older releases: to receive a fix, update to the current release (admin guide, section 1.3). The update check on the System page shows when a newer release exists.

## How we look for problems ourselves

- A release is not published while a library it pins has a known vulnerability, unless that vulnerability is recorded as unreachable with a review date.
- The published images and the pinned libraries are checked again every day, so a vulnerability disclosed between releases is seen within a day.
- Every release image is built with the operating system security fixes available on the day it is built.
- The build runs only reviewed code: the GitHub Actions it uses are named by commit hash and the base images by digest.
- The backend and the flow collector run their processes as an unprivileged user, not as root.

The admin guide, chapter 16 "Security notes", describes what Port-Sight stores, what it exposes on the network and how secrets are handled.

## Scope

This policy covers the Port-Sight software, its published container images, its install and update scripts, and the licence service at `keys.port-sight.com`.

## Contact

KABIN Labs LLC
support@kabinlabs.com
