# Changelog

## 1.1.0

- Convert into a standard GitHub Home Assistant Add-on repository (`repository.yaml`, `DOCS.md`, `translations/`).
- Fix `interval_minutes` JSON parsing bug by switching from `sed` to `jq`.
- Add automatic certificate discovery across `letsencrypt/live/*` (picks the valid certificate with the latest expiry).
- Add configurable `domain`, `npm_slug`, `cert_subdir`, `min_valid_hours`, `backup_keep_count`, and `watch_changes`.
- Add timestamped backups under `/ssl/npm_cert_sync_backups/` with automatic rotation.
- Add `inotifywait` real-time renewal detection with periodic fallback.
- Support all Home Assistant architectures (`aarch64`, `amd64`, `armhf`, `armv7`, `i386`).

## 1.0.0

- Initial local add-on release for `amd64`.
