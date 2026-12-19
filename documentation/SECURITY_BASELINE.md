# Security baseline

- Core catalogue operation requires no network connection or remote service.
- Generate a random database key per installation and store it using OS-protected storage.
- SQLCipher must be linked and verified. Plain SQLite fallback is not acceptable for production.
- Android: Keystore-backed encrypted preferences protect the key material.
- iOS: Keychain with `WhenUnlockedThisDeviceOnly` protects key material.
- Reference images are copied into app-private storage, re-encoded, size-limited and hashed.
- Roles planned: Owner, Manager, Employee. Enforce authorization in repository/domain services, not only UI visibility.
- Audit records should be append-only through repository APIs; add DB triggers and integrity tests before production.
- Do not claim completed authentication, tamper-proof audit or certified encryption before tests pass.
