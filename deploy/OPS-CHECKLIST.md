# Memowe 自用部署核对清单

面向「一对伴侣、受限网络先配对」的最小运维步骤。示例域名仍是文档里的 `memowe.example.com`；**仓库内没有已确认的真实公网/内网主机名、密钥或现网 `.env`。** 未拿到实际机器与密钥前，不要把下面命令当成已完成的生产部署。

## 1. 受限网络部署（Issue 1）

1. 准备一台可装 Docker Engine + Compose 的主机，开放 TCP 80/443，域名 A/AAAA 指向该主机。
2. 复制根目录 `.env.example` 为 `.env`，填写：
   - `MEMOWE_DOMAIN`
   - `POSTGRES_PASSWORD`（`openssl rand -hex 32`）
   - `MEMOWE_SECRET_KEY`（`openssl rand -hex 32`）
3. 在项目根执行：`docker compose up -d --build`
4. 检查：`curl -fsS "https://$MEMOWE_DOMAIN/api/health"` 应返回 `{"status":"ok"}`
5. 仅在受信网络用两台手机完成创建空间与邀请码配对。
6. 配对成功后，把 [`Caddyfile.close-create-space.snippet`](Caddyfile.close-create-space.snippet) 并入 [`Caddyfile`](Caddyfile) 的站点块、`reverse_proxy` 之前，然后重载 edge：
   - `docker compose exec edge caddy reload --config /etc/caddy/Caddyfile`
7. 用未配对设备或 `curl -X POST "https://$MEMOWE_DOMAIN/api/spaces"` 确认公网创建被 403。

仍缺：真实主机、域名解析、`.env` 密钥、推送凭据（若要做 Issue 3）。

## 2. 空库备份与恢复演练（Issue 2）

在**尚未写入真实回忆**的空或可丢弃实例上：

```shell
./deploy/scripts/backup-volumes.sh
BACKUP_DIR=./backups/<上一步目录名> CONFIRM_RESTORE=YES ./deploy/scripts/restore-volumes.sh
curl -fsS "https://$MEMOWE_DOMAIN/api/health"
```

`restore-volumes.sh` 有覆盖确认门闩：非交互运行须设 `CONFIRM_RESTORE=YES`，交互终端须手动输入 `YES`，否则在调用 Docker 之前退出。

脚本会转储 Postgres（`pg_dump -Fc`）并打包 `/data/media`。对已有真实数据的库执行 restore 前必须另做确认。

仍缺：一台可演练的 Compose 主机与卷。本仓库云电脑工作副本没有 Docker，无法在此环境完成演练。

## 3. 写入真实回忆前的产品确认（Issue 4）

首版**无端到端加密**；服务器管理员默认可读取已上传资料（聊天、媒体、手记等）。写入真实回忆前需 Benjamin 书面确认接受该模型。
