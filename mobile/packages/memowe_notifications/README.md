# 手机系统通知

用户在设置里点开通知后，调用 `app.memowe/notifications` 通道的 `enable`。成功会返回 `platform`、`provider`、`token`。把三个字段连同当前用户的 Bearer 凭据 POST 到 `/api/devices`。关闭时先用相同字段 DELETE 这个接口，然后调用通道的 `revoke`。打开 App 时已选择开启通知的成员可以刷新设备令牌。未经用户选择时不会主动请求系统权限。

**iOS** 使用 Apple 的 APNs。Runner 工程已启用 Push Notifications 并绑定 Runner/Runner.entitlements。Debug 与 Profile 默认使用 development，Release 默认使用 production。真机签名时选择已启用推送的 App ID、开发团队和匹配的描述文件；若构建方式不同，可在 Xcode 调整 MEMOWE_APS_ENVIRONMENT，并将服务器 MEMOWE_APNS_SANDBOX 配置为与有效签名相同的环境。App 自己完成 Flutter 原生插件注册，插件通过 Flutter 的 app delegate 注册设备。

**Android** 默认构建可以在没有 Google Play 服务的设备上使用聊天和前台同步。要构建支持 FCM 的版本，给 Gradle 构建进程设置 `MEMOWE_ENABLE_FCM=1`，或 Gradle 属性 `memoweEnableFcm=true`。App 在调用通道时传入 Firebase 客户端配置字段 `fcmAppId`、`fcmSenderId`、`fcmApiKey`、`fcmProjectId`。字段来自对应 Android 包名的 Firebase 项目。服务账号密钥只放服务器。Android 13 及以上开启时请求系统通知权限。国内厂商注册需针对实际手机接入其原生 SDK 后向后端注册 `gateway` 设备。

**联调** 应用退到后台，在另一台手机发消息，收到“你们的空间有新动态”后打开 App 核对会话。拒绝系统权限时仍能通过聊天页连线或重开补收。要验证实际推送需相应平台凭据和可用目标设备。[Apple APNs](https://developer.apple.com/documentation/usernotifications/registering-your-app-with-apns) · [FCM Android](https://firebase.google.com/docs/cloud-messaging/android/get-started)

### 纪念日本机提醒

从两人空间读取 `state.anniversaries`。用户打开开关时调用 `scheduleAnniversaries`，传入 `{anniversaries: [...], requestPermission: true}`。开关已开启时，每次日期变更或 App 恢复前台再传入完整列表，设置 `requestPermission: false`。关闭开关、退出或解绑后调用 `clearAnniversaries`。这两个方法独立于云推送注册，成功返回空值。各记录包含 UUID、标题、ISO 日期和布尔值 `annual`。

设备按当地上午 9 点提醒，通知只显示“今天有你们的纪念日”。起始年份以前不会提醒；每年 2 月 29 日只在有效闰年排期。iOS 预约最近 48 次有效日期，在 App 同步时补充。Android 使用非精确闹钟，系统省电可能使通知延后；重启、调整时间或时区后用设备私有保存的日期重新计算下一次。单次过期日期会自动跳过。云推送服务不会收到纪念日标题或日期。[Apple 日历通知](https://developer.apple.com/documentation/usernotifications/uncalendarnotificationtrigger) · [Android 闹钟](https://developer.android.com/develop/background-work/services/alarms)
