# NPM Certificate Sync

自动将 Nginx Proxy Manager (NPM) 续签的 Let's Encrypt 证书校验、备份并同步到 Home Assistant OS 的 `/ssl/` 目录，并在证书真正发生变化时通过本地 Webhook 通知 Home Assistant 重启依赖该证书的加载项（例如 Asterisk）。

## 功能特点

- **自动发现证书**：默认自动扫描 NPM 的 `letsencrypt/live/` 目录，按设定域名筛选合法证书并选择有效期最长的一份，不再怕重建证书后 `npm-2` 变成 `npm-3`。
- **严格校验**：同步前验证域名（SAN）、剩余有效期以及证书与私钥的公钥指纹配对；替换前先写入临时文件二次校验，防止损坏线上证书。
- **时间戳备份与自动轮转**：每次更新前自动备份旧证书到 `/ssl/npm_cert_sync_backups/YYYYMMDD-HHMMSS/`，按设定份数自动清理旧备份。
- **实时监听 + 定时兜底**：通过 `inotifywait` 实时感知续签事件（几秒内同步），同时保留定时轮询兜底。
- **最小权限安全设计**：仅只读挂载 `all_app_configs`、读写挂载 `/ssl`，不持有 Supervisor Token / `hassio_api` 权限。

## 配置说明

| 选项 | 默认值 | 说明 |
| --- | --- | --- |
| `domain` | `""` | 需要校验并匹配的域名（如 `www.example.com`），强烈建议填写。 |
| `npm_slug` | `a0d7b954_nginxproxymanager` | NPM 加载项的配置目录名。 |
| `cert_subdir` | `""` | 可选，强制指定如 `npm-2`。留空则自动扫描匹配。 |
| `interval_minutes` | `60` | 定时兜底检查间隔（5–1440 分钟）。 |
| `min_valid_hours` | `24` | 源证书最小剩余有效期（小时）。 |
| `backup_keep_count` | `5` | 历史备份保留份数（0 为不备份）。 |
| `watch_changes` | `true` | 是否开启 `inotify` 实时监听。 |
| `webhook_id` | `""` | 证书更新后调用的 Home Assistant 本地 Webhook ID。 |

## 配合 Home Assistant 自动化重启 Asterisk

在 Home Assistant 中新建一条自动化（将 `YOUR_LONG_RANDOM_WEBHOOK_ID` 替换为至少 32 位随机字符串，并在本加载项的 `webhook_id` 中填入相同的值）：

```yaml
alias: Restart Asterisk after NPM certificate sync
triggers:
  - trigger: webhook
    webhook_id: YOUR_LONG_RANDOM_WEBHOOK_ID
    allowed_methods:
      - POST
    local_only: true
actions:
  - action: hassio.app_restart
    data:
      app: 3e533915_asterisk
mode: single
```

> **提示**：如果你的 Home Assistant 版本仍使用旧服务名，可将 `hassio.app_restart` / `app:` 改为 `hassio.addon_restart` / `addon:`。
