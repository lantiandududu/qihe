# 岚契后端部署模板

- 公网 API 基址示例：`https://your-domain.example/lanqi`
- 本机监听：`127.0.0.1:8011`
- systemd 服务：`lantian-law.service`
- 稳定数据：`/var/lib/lantian-law`
- 环境变量：`/etc/lantian-law/backend.env`（权限 `0600`，不进入 Git）
- 代码版本：`/srv/lantian-law/releases/<timestamp>`，`current` 指向当前版本

App 请求 `api/...`，Caddy 会剥离 `/lanqi` 前缀后转发给 FastAPI。
AI 密钥、JWT 密钥、生产域名和账号白名单只保存在服务器环境或私有构建参数中，不写入 iOS App 源码或仓库。
