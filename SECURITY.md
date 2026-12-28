# Security Policy

## Supported Versions

Only the latest release on `main` receives security fixes and updates.

| Version | Supported |
| ------- | --------- |
| Latest release (`v0.1.x`) | Yes |
| Older releases | No |

## Reporting a Vulnerability

Please **do not** open a public issue for security vulnerabilities.

Instead, report vulnerabilities privately through GitHub's Private Vulnerability Reporting:
https://github.com/otherhours/kerb/security/advisories/new

Include as much detail as possible (steps to reproduce, macOS version, Kerb version, and impact). We aim to acknowledge reports within 3 business days and coordinate a fix before public disclosure.

## Privacy & Local Processing

Kerb processes all images, Vision OCR, PII detection, redaction, and caching strictly locally on your Mac. No image contents or extracted text are transmitted to external servers.

### Updates & Zero Phone-Home Policy

- Kerb makes zero external network requests — no telemetry, analytics, crash reporters, cloud OCR, or in-app GitHub update checks.
- Updates are intentionally kept outside the app via the `otherhours/tap` Homebrew Cask or GitHub Releases. Release DMGs are ad-hoc signed and published with SHA-256 checksums (`kerb-<version>.dmg.sha256`).
- Kerb is currently **unsandboxed** (it does not ship an App Sandbox entitlement), so its local-only guarantee relies on making zero network calls in code.
