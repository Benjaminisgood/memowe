# Memowe API

从本目录使用 Python 3.11 或以上版本，安装 `requirements.txt` 到虚拟环境。首次启动运行 `python manage.py migrate`，随后运行 `uvicorn memowe.asgi:application --host 127.0.0.1 --port 8000 --workers 1`。HTTP 和 WebSocket 都由同一 ASGI 服务提供。单进程的内存频道层仅服务同一 API 进程，扩到多进程时需先配置共享通道层。SQLite 默认为开发用途，可用 `MEMOWE_SQLITE_PATH` 调整位置。

生产环境配置 `DATABASE_URL=postgresql://账号:密码@数据库主机/库名`、高熵的 `MEMOWE_SECRET_KEY`、`MEMOWE_ALLOWED_HOSTS`（逗号分隔的域名）及 `MEMOWE_MEDIA_ROOT`，在反向代理终止 TLS 并转发 WebSocket 升级。数据库使用 UTF-8。保持媒体卷私有，所有附件下载经 API 鉴权。目前创建首个空间的接口允许匿名请求。如果只给一对伴侣内测，可先在受限网络创建空间，然后在反向代理仅对受信网络开放 POST /api/spaces。双方使用带有 Bearer 凭据的普通业务接口；加入空间仍需要一次性有效邀请码。发布或升级容器前运行数据库迁移。检查 `GET /api/health` 并分别用两端访问 `/api/state`。

## 系统通知

API 在保存聊天消息的数据库事务内为对方已注册设备写待发记录。单独启动 `python manage.py send_push` 执行通知；`--once` 只取一项。不配置提供方时不会对外发送。锁屏文案固定为“你们的空间有新动态”，待发记录不复制消息正文。后台上游接受不代表手机已显示。失败按退避重试，识别失效令牌后删除注册。轮换恢复码、解绑和手动关闭都会清除对应设备。

| 提供方 | 服务端环境变量 |
| --- | --- |
| APNs | `MEMOWE_APNS_TEAM_ID`、`MEMOWE_APNS_KEY_ID`、`MEMOWE_APNS_KEY_FILE`（只读挂载 .p8）、`MEMOWE_APNS_TOPIC`（Bundle ID）。开发包增加 `MEMOWE_APNS_SANDBOX=1`。 |
| FCM HTTP v1 | `MEMOWE_FCM_PROJECT` 和 ADC 服务凭据。使用专用服务账号时以 `GOOGLE_APPLICATION_CREDENTIALS` 指向私有文件。 |
| 已部署的消息网关 | `MEMOWE_PUSH_GATEWAY_URL` 和 `MEMOWE_PUSH_GATEWAY_TOKEN`。网关接收 Bearer 鉴权的 POST JSON，含 `platform`、`token`、`title`、`body`。2xx 表示接受，410 表示设备失效。自有网关需使用 HTTPS。 |

客户端注册和撤销均使用 `/api/devices`，分别用 POST 与 DELETE，正文为 `{"platform":"ios","provider":"apns","token":"设备令牌"}`。Android 可用 `fcm` 或已接入的厂商 `gateway`。设备令牌不写入日志。[Apple 推送认证](https://developer.apple.com/documentation/usernotifications/establishing-a-token-based-connection-to-apns) · [FCM HTTP v1](https://firebase.google.com/docs/cloud-messaging/send/v1-api)

## 导出与验证

`GET /api/export?scope=personal` 下载当前成员的 ZIP，包含可读文本、JSON 索引与本人媒体。共同导出先 POST `/api/export/requests`，由另一位成员 POST `/api/export/requests/<id>/approve`。两端随后均可 GET `/api/export?scope=shared&request_id=<id>`。授权持续至申请后 24 小时；共享资料发生修改时需重新取得同意。共同导出只包含共同记录引用的分享版和获批时已生成的游戏图。解绑后可凭本人独立恢复码 POST `/api/export/personal-recovery`，正文为 `{"recovery":"个人恢复码"}`，取回个人 ZIP。

运行 `python manage.py test`。要实际验证 SQLite 的并发配对和余额锁，请把 `MEMOWE_SQLITE_TEST_PATH` 指向一个专用、可由测试创建和删除的临时数据库路径。PostgreSQL 集成测试会建立和清理测试库，应使用单独的开发实例和有建库权的测试账号。绘图进程和媒体处理见 [artmedia](artmedia/README.md)。

### 共同纪念日

POST `/api/anniversaries` 接受客户端生成的 `id`、`title`、`date`（YYYY-MM-DD）和 `annual`（布尔值）。两个成员均可以 PATCH 或 DELETE `/api/anniversaries/<id>`。删除后重发旧的离线创建请求会保留撤回状态。`GET /api/state` 的 `anniversaries` 数组和 `since` 版本同步返回更新。日期存为日历日，设备是否提醒由各自的本机开关决定。

一对伴侣已经建好空间后，可以把下面的规则放在 `deploy/Caddyfile` 站点块的 `reverse_proxy` 前，重新加载 Caddy 即可关闭从公网新建其他空间的入口。现有成员的登录、换机和邀请码配对继续使用各自的接口。

```caddyfile
@new_space {
    path /api/spaces
    method POST
}
respond @new_space 403
```

### 星球、真实地点与人物备注

活动继续接受 `places` 地名列表。保存活动时可同时提交 `location_pins`，每项含 `place` 和已有的 `location_id`，或含 `place`、WGS84 的 `latitude`、`longitude` 和可选的 `kind`。类别可为 home、dining、park、cinema、station、landmark、other。活动和坐标在同一事务落库。可以随时 PUT `/api/activities/<id>/location` 补充一项，或使用相同路径 DELETE `{"place":"小面馆"}` 移除它。

`GET /api/state` 的每个活动通过 `locations` 将地名映射到地点 UUID。`planet.locations` 给出坐标、类型、关联的活动和模型元数据。一次已发生的活动会自动解锁它标注的地点，计划中的地点可以预览。缺少坐标的旧回忆仍完整保留。重复记录同一地点只会增加关联回忆。地名相同且 GPS 相距在 15 米以内时沿用已有地点，精确坐标一致或主动选择同一 UUID 也会沿用原地点。星球依唯一已解锁地点数量在 1、3、6、10……处升级。撤回活动、取消或移除定位会重新计算地块。最后一条关联移除后，相应坐标和地点模型随之删除。历史版本的单人足迹接口仍可读取和写入。恋爱币及情感值通过空间的 `wallet` 取得。

旧版客户端可以对目前活动中的人物分别 PUT `/api/npcs/<npc_id>/note`，正文为 `{"text":"她喜欢清汤面"}`，上限 1200 字。DELETE 同一路径移除自己的备注。快照的 `npc_notes` 标明每条备注的作者。NPC 离开社交圈后，其备注从共享视图消失，个人导出仍含自己写过的备注。

NPC 页只读。`GET /api/state` 的 `npc_entities` 保存人物、物件与其媒体清单，`npc_relations` 的 `source_id`、`target_id` 和 `label` 表示可逐条追溯的有向关系。端点可以是本空间内任一成员、人物或物件。聊天中明确请 AI 维护时，工作进程一次写入相关变更，并发回结果；普通询问只读取资料。

聊天中的共享照片沿用照片上传接口。`POST /api/messages` 也接受带 `id`、可选的 `text`、`reply_id`、`utc_offset_minutes` 和单个 `file` 的 multipart 表单，可以发送最多 12 MiB 的自包含静态 GLB。引用附件时，模型仅获得文件名称、类型和编号。两位成员经鉴权从 `GET /api/chat/npc-media/<消息 UUID>` 查看内容。撤回原消息会移除相应卡片上的附件。

聊天普通文件先通过 `POST /api/assets` 上传。multipart 字段为 `id`（重试时沿用同一个 UUID）、`kind=file`、`visibility=shared` 和 `file`。单个文件须非空，最大 12 MiB。成功返回 `id`、`name`、字节数 `size` 及 `mime_type`。发送者再用 JSON 向 `POST /api/messages` 提交消息 UUID 和 `asset_id`，可附 `text` 或 `reply_id`。对方同步后从消息的 `file` 字段获得文件编号、名称、大小和 MIME 类型，用自己的凭据请求 `GET /api/assets/<id>` 即可下载原始字节。服务端按 `application/octet-stream` 附件返回。对方仅可下载仍被本空间可见消息引用的文件。

### 自定义地点模型

上传文件可由 Blender 的 glTF 2.0 导出器生成，采用静态三角面、嵌入式网格和 PNG/JPEG 纹理。支持常见 PBR 材质。单件不超过 12 MiB，所有场景实例合计最多 25 万顶点、40 万三角面。单张纹理最长边 4096 像素，总像素最多 16,777,216。服务端验证 GLB 文件头、数据段、访问范围、场景树、三角面及纹理，拒绝外链依赖和未经支持的扩展。[Khronos glTF 2.0 规范](https://registry.khronos.org/glTF/specs/2.0/glTF-2.0.html)

`/api/planet/locations/<UUID>/model` 需要当前情侣空间的 Bearer 凭据。空间快照中地点的 `model_version` 从 0 开始递增，`model` 为空或给出 `version`、`author_id`、`sha256`、`size`、`name`。POST 发送 multipart 表单 `file` 和 `expected_version`，DELETE 发 JSON `{"expected_version":1}`。GET 返回 GLB 原始字节。上传成员可以替换、移除模型，伴侣可以读取。状态冲突返回 409，客户端应刷新再编辑。版本和原件在同一个数据库事务中保存。个人 ZIP 收入本人上传的模型，双方授权的 ZIP 收入当前地点模型及其索引，文件位于 `models/<UUID>.glb`。

地图缩景采用独立的 `/api/planet/locations/<UUID>/miniature`，同样支持按版本上传、下载与恢复默认。摘要位于 `miniature` 与 `miniature_version`，透明 PNG 从需要鉴权的 `/miniature/preview?sha256=<缩景哈希>` 获取。已有空间升级时保留此前在街区使用的外观。新的缩景在数据库写入前渲染，旧缩景首次查看时补出预览。归档同时保留 `miniatures/<UUID>.glb` 和室内模型。

服务器通过 Blender 无头 CPU 渲染缩景。应用镜像已安装 Blender；本地可将 `MEMOWE_BLENDER` 指向 Blender 可执行文件。上传的 GLB 会先经过上述验证。渲染失败会保留现有缩景。

### 三个场馆和个人账户

更新到含 `0007_personal_wallets_and_venues` 的版本时执行 `python manage.py migrate`。旧共同恋爱币扣除已购装饰的花费后按现有席位均分，多出的一枚给先加入的人，单席空间保留全部余额。此后每天第一段已发生的活动奖励一枚币给该活动的发起人，两人都向同一段活动留下内容时仍积累一点共同情感值。

`state.wallet.coins` 是当前登录成员的钱包。`balances` 按成员 ID 给出各自余额，`growth` 是两人共用的情感值。三馆数据在 `state.venues`，包含 `exhibits`、`listings`、`inventory`、`tasks`、`feelings`。

- 纪念馆通过 `POST /api/venues/exhibits` 原子上架名称、说明和可选的 GLB 原件。对带模型的展品发送 multipart 的 `id`、`title`、`description`、`file`，文本展品也可以发送 JSON。双方凭成员令牌都可从 `/api/venues/exhibits/<id>/model` 取得原件，作者能撤下展品。个人恢复导出包含自己未撤下的展品和 GLB。
- 星球商店的发布者设置价格及使用后可增加的情感值。购买时从买家个人钱包划给卖家。每张卡用独立的购买 UUID 标识，限持有人核销一次。商品下架后，已购的卡仍在库存，两个人都能看到核销记录。
- 任务发布给伴侣，对方接取并完成后由系统发放约定的恋爱币。只有未接取的任务可以由发布者撤下。
- 任一成员都可以在 `POST /api/venues/feelings` 提交正数 `amount`、本次操作 UUID 和可选理由。共同情感值按该数额减少，最低为零，双方可以查看署名和时间。购买、核销、任务和情感调整均在工作区事务中处理，同一个操作重试只生效一次。

### 双人聊天中的 @AI

发言照常走 `POST /api/messages`。服务端从登录凭证取得发言人身份，当文字中提及空间的 AI 昵称或 `@AI` 时，把待处理请求和 AI 消息一起入库。AI 消息的 `author_id` 为 null，`role` 为 `assistant`。卡片中的 `requester_id` 标明发起请求的成员，两位成员独立的 ID 和署名随上下文进入模型。客户端可以在发送时提供 `utc_offset_minutes`，用于解释“明天下午”这类表达。

双方从 `GET /api/state` 的 `agent_name` 读取共同昵称。任一方可通过 `PUT /api/chat/agent/name` 提交 `{"name":"小芽"}`。原作者可通过 `PATCH /api/messages/<id>` 提交 `text`、`expected_edit_version` 和可选的 `utc_offset_minutes`，在已发消息上补充提及。保留原来的消息 ID、作者、发送时间，新版本带有 `edited_at` 和 `edit_version`。

配置 `MEMOWE_CHAT_AGENT_URL`（完整的工具调用接口，例如 `http://model:8000/v1/chat/completions`）和 `MEMOWE_CHAT_AGENT_MODEL`。需要鉴权的模型填入 `MEMOWE_CHAT_AGENT_TOKEN`。Compose 的 `chat-agent` 服务负责处理请求；本地启动时另开终端运行 `python manage.py process_chat_agent`。模型服务暂时不可用时，聊天卡会显示失败，发起方可以重试。

模型读取本次请求、带署名的近期对话、被引用的消息与相关共享资料，在回答、追问和拟定行动之间做选择。可以起草手记、约定和展品，也能修改已有约定或展品。每项提案都会先以卡片发到聊天。两人分别向 `POST /api/chat/agent/cards/<id>/review` 提交 `decision: "approve"` 和看到的卡片 `revision` 后才会写入。

`decline` 结束这项提案。编辑待审请求时，双方需重审新版本。带着旧版号的审批返回 409。已执行提案保留原结果，重复确认或编辑原句都不会再次执行。失败卡由发起人在 `POST /api/chat/agent/cards/<id>/retry` 重试。正式空间的聊天内容会发送到管理员配置的模型服务，应按两个人接受的数据使用范围选择服务。

### 聊天与共同回忆搜索

各页顶部的搜索从手机上已同步的会话查找消息正文。「全部」和「共同回忆」也会调用 `POST /api/chat/memories/search`，在本空间查找可见的记恋、地点和人物资料。来源可直接打开或发回聊天，再引用它向 @AI 提问。

### 可选插件「小孩来访」

`child_visit` 使用自己的 Django 迁移、数据表和 `/api/plugins/child-visit/` 接口，复用双人登录和模型端点。默认提供插件入口，每位成员初始均为关闭。在排除该插件的部署上设置 `MEMOWE_CHILD_VISIT_PLUGIN=0`，构建对应客户端时传 `--dart-define=MEMOWE_CHILD_VISIT_PLUGIN=0`。

双方各自开启后，插件在 6–24 小时之间随机选取下次敲门时间，并在打开聊天页或插件时检查。邀请保留两小时。每次都要两个不同成员同意，角色才会在插件房间开口。模型收到最近最多 16 句来访台词。关闭插件或结束来访会清空房间；闲置一小时后的房间会在下一次访问时清理。
