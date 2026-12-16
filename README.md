# Home Assistant Add-on: NPM Certificate Sync

将 Nginx Proxy Manager (NPM) 续签的 Let's Encrypt 证书自动校验、备份并同步到 Home Assistant OS 的 `/ssl/` 目录，并在证书变更后通过 Webhook 触发自动化重启依赖证书的加载项（如 Asterisk）。

## 安装方式

1. 打开 Home Assistant，进入 **设置 > 加载项（或应用） > 加载项商店**。
2. 点击右上角菜单 **⋮ > 仓库**。
3. 添加本 GitHub 仓库地址：
   ```text
   https://github.com/Yunlliang/ha-addon-npm-cert-sync
   ```
4. 刷新商店后，找到 **NPM Certificate Sync** 并点击安装。
5. 按照加载项内的 **文档（Documentation）** 标签页配置 `domain` 和 `webhook_id`，然后启动即可。
