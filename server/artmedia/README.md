# 私有附件与自托管美术

客户端以 Bearer 凭据访问核心服务的活动双人空间。私有媒体目录与 PostgreSQL 一起备份，反向代理只转发 API，不提供该目录的静态文件服务。上传图片自动校正方向、移除元数据，支持 JPEG、PNG、WebP 和 GIF 的首帧，图片最多 2400 万像素，上传及转换结果上限 12 MiB。票据可为上述图片或未加密 PDF，PDF 保留完整原始字节。分享 PDF 前由上传者检查里面的个人资料。

| 操作 | 请求与返回 |
| --- | --- |
| 上传 | `POST /api/assets`，multipart 字段 `file`、`kind=photo\|ticket`，可选客户端 `id` UUID。成功返回 201 与 `{id, kind, mime_type, size, name}`；同一上传者重放原字节与类型返回 200，身份或内容冲突返回 409。 |
| 素材库 | `GET /api/assets` 返回本人的 `{assets, next_cursor}`，每页 50 项，下一页用 `?cursor=<next_cursor>`。条目含 `visibility` 和可空的 `original_id`。 |
| 读取 | `GET /api/assets/<uuid>`，返回流、真实 MIME 和私有缓存指令。票据 PDF 附带可下载的文件名。 |
| 读取美术 | `GET /api/state` 的 `art` 每项含 `id、kind、subject_id、asset_id、status`。resident 对应本人用户 ID，scene 对应活动 ID，npc 对应人物 ID，标识符均为字符串。状态为 queued、running、ready、failed；仅 ready 有资源可下载。 |

## 分享范围与选页遮挡

两人各自拥有素材库。分享候选 `visibility=shared` 只有被自己的有效消息或活动回应引用后，伴侣才能通过直链读取。撤销最后一处共享引用后，伴侣失去读取权。`visibility=private` 只进本人素材库，不能附在共同记录上。`keep_original=true` 另存一份仅上传者可读的字节级原件；其 UUID 不可充当共享附件。删除自己分享的素材 `DELETE /api/assets/<uuid>` 会移除关联原件及业务引用，旧客户端按原 UUID 重试也无法恢复它。单独删除私有原件不会删除已分享的版本。

手机上通过真实图片或 PDF 预览拖框打码、选页。PDF 默认只选第一页，最多可选 8 页，完整原始 PDF 需显式选择。手机把实际看到的像素合成新的文件；默认仅上传处理结果。勾选另存原件时，请求附 `file` 原件、`share_file` 本机处理结果及 `keep_original=true`。两份文件各自上限 12 MiB，反代请求体上限至少 26 MiB。选“使用完整 PDF 原件”意味着伴侣在收到这份附件后也能读取其中的内嵌文本与元数据。

其他 API 客户端也可让服务器从 `file` 生成分享版，传 `pages=1,3` 及 `redactions=[{"page":1,"rect":[0.1,0.2,0.8,0.4]}]`。页码从 1 开始，坐标为左上角起算的归一化左、上、右、下。PDF 重新栅格化为新页面，省略的页、被挡像素与原文件的文本层不写入分享版。采用服务器处理时，完整输入会先传到自己的服务器。文件上传身份以首次采用的全部隐私选项和文件内容核对，改变选择后请使用新的 UUID。

## 运行绘图

在具备 GPU 或可接受推理速度的设备上运行可信的 ComfyUI，并安装自己有权使用、兼容标准 SD 1.5 或 SDXL 管线的 checkpoint。后台工作进程需要能访问该设备，手机只需连接应用 API。ComfyUI 应位于内网，输出与输入目录也应限制访问。默认不需要外部服务密钥。以下环境变量为示例，checkpoint 名称必须与 ComfyUI 本身显示的文件名匹配。

```sh
export MEMOWE_COMFY_URL=http://127.0.0.1:8188
export MEMOWE_COMFY_CHECKPOINT=your-local-sd15-model.safetensors
python manage.py render_art
```

容器里的 127.0.0.1 指该容器自身。部署时将 URL 改成工作进程能解析的 GPU 主机或 ComfyUI 容器地址。未配置上述变量时可直接运行聊天与票夹；美术任务保留为 queued，配置好后重启工作进程即可处理。一次提交或轮询用 `python manage.py render_art --once`。连续四次失败的任务记为 failed，排查模型、网络或本地文件后用 `python manage.py render_art --retry-failed` 重新运行。

AI 定稿发布前，工作进程把画面缩至最长边 96 像素，检查各颜色通道的亮度跨度。透明图同时检查透明度和预乘后的颜色，每个通道忽略两端各约 0.2% 的离群像素。若所有通道的跨度都不超过 4 个 8 位色阶，系统记录 `blank_model_output`，丢弃这次结果并重新提交任务。连续四次失败后任务转为 `failed`；接口 `state.art[].error_code` 提供原因。排查 ComfyUI 模型、VAE 和浮点精度后可用 `--retry-failed`。检查只在发布 AI 插画时运行，纯色照片、已遮黑的票面与用户原件均沿用附件保存流程。画面通过这项检查后仍需另外验收人物一致性与画质。

内置 `workflows/portrait.json` 使用 ComfyUI 标准节点，以适合 SD 1.5 的 512 × 512 像素生成头像。头像采用虚构成年角色的头肩近景，提示词强调可见五官和素色背景。两位角色共享一种点缀色，模型依各自的种子自由设计面貌和装束。内置 `workflows/scene.json` 将两幅已定稿角色图作为 img2img 的参考，使用 LoadImage → VAEEncode → KSampler 生成双人活动插画。场景提示词按粗粒度活动类别指定互动，例如二人在公园并肩散步。角色相似度仍取决于 checkpoint、采样和模型本身。两个 JSON 都是 API 格式。协议测试检查构图提示、种子及参考图传递，人物数量与相似度需要目测真实结果。

自定义 API 格式工作流可用 `MEMOWE_COMFY_PORTRAIT_WORKFLOW`、`MEMOWE_COMFY_SCENE_WORKFLOW` 指定容器内文件。节点支持模型名 `$CHECKPOINT`、正向提示 `$PROMPT`、整数种子 `$SEED`、参考图路径 `$REFERENCE` 和场景负向提示 `$SCENE_NEGATIVE`。工作流需要一个 SaveImage 最终输出。图库保存首个 output 图像；使用多输出工作流时请只保留目标图的 SaveImage。可自行换用训练过的参考图模型。模型只收到已生成的人物图与粗粒度活动类别。票根、人像、聊天正文和精确地址不会被发给模型。工作流与参数示例参见 [ComfyUI 官方 API 示例](https://github.com/Comfy-Org/ComfyUI/blob/master/script_examples/websockets_api_example.py)。

核心服务在同一业务事务内调用 `enqueue_pair`、`enqueue_npc`、`enqueue_creation`。同一对象、同一题材复用已定稿结果。撤回活动、人物或相关素材调用 `invalidate`，解绑调用 `revoke_workspace`。每次任务带修订号和短租约，已失效的工作者无法发布结果；轮询中断后可接用已保存的模型任务号。定稿图片由两个客户端读取同一私有文件，源记录与奖励在模型离线时也能提交。ComfyUI 在自身目录保留工作文件，管理员需按部署保留策略清理这些目录。


### 已测本机配置

在 Apple M5、32 GB 统一内存上，以 PyTorch 2.8.0、ComfyUI v0.3.26、SD 1.5 的 FP16 safetensors 权重完成本机推理。该组合用 MPS 半精度采样曾返回纯黑 PNG；同一模型与种子改用下列选项后可输出彩色图。不同硬件及运行版本需要单独验证。首次运行用虚构角色检查脸部、人物数量及双人场景；任务返回成功只证明文件已生成。[测试权重](https://huggingface.co/Comfy-Org/stable-diffusion-1.5) · [ComfyUI 源码](https://github.com/Comfy-Org/ComfyUI)

```shell
python main.py --listen 127.0.0.1 --port 8188 --disable-all-custom-nodes \
  --force-fp32 --fp32-text-enc --cpu-vae --use-split-cross-attention
```

本机运行 ComfyUI 与工作进程可使用回环地址。在两台机器间使用内网连接时，需只允许工作进程访问推理服务。头像和场景各用不同的工作流；场景参考在同一张 1024 × 768 的渐变画布上以柔和边缘放入两幅头像，避免模型沿着硬直边继续画分栏。即使启用参考图，模型仍可能添加人物或改变五官。

### 居民服装配色

服务端在本机从已完成的居民图估计衣服的主色和辅色。采样集中在画面下方的躯干区域，结合边缘背景、面部主色、透明度和亮度过滤，再统计色块。配色和当前空间的素材 ID 一同缓存，更换居民图会触发重新采样。现有头像原件完整保留。`GET /api/state` 把两个十六进制颜色放在对应成员的 `outfit_palette` 中。图片不可用或没有两种可靠颜色时返回空数组，3D 居民可沿用 Blender 的服装材质。
