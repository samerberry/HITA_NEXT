# HITA NEXT 课程实况窗

当前仅开放课程 `SCHEDULE`。每节课复用同一个 `activityId`，课前创建、上课更新，在**开课 5 分钟后**撤下。若课程提前结束或预约被撤销，则提前撤下。调测使用独立的 OBS 私有桶、发送配置、共享密钥、同步地址及设备安装凭证。请勿将调测环境直接切换到生产。

## 展示规则

以 08:00 开始、时长 45 分钟的示例课程为例。

| 阶段 | 卡片标题 | 副文本 | 胶囊 |
| --- | --- | --- | --- |
| 课前提醒时段 | 即将上课 · 示例课程 | 示例教室 · 08:00 上课 | 倒计时及教室 |
| 08:00 至 08:05 前 | 上课中 · 示例课程 | 示例教室 | 上课中及教室 |
| 08:05 起 | 移除卡片，不保留存档 | 无 | 隐藏 |

卡片和胶囊使用同一教室短名。去掉校区前缀和空白后，保留末尾最多 8 个字符，以免丢失房间号。请先确认手机安装包的 `entry/src/main/resources/rawfile/` 中包含胶囊图标 `course_live_icon.png` 和辅助图片 `course_live_picture.png`。创建、更新均使用 [Push Kit 辅助区图片](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/push-scenariozed-api-request-param/#extend)，设置 `notificationData.extend.type = 3` 和 `image = "course_live_picture.png"`，显示区域为 44 × 44 vp。

## 本地验证与打包

在仓库根目录运行以下命令。需要 Python 3.9+、Node.js 及 npm，首次构建需要访问 npm 仓库。

```sh
node --test scripts/liveview-cloud.test.cjs
python scripts/package-liveview.py
```

脚本在临时目录按锁文件运行 `npm ci --omit=dev --ignore-scripts --no-audit --no-fund`，解压验证入口、依赖、HTTP 监听参数及启动文件权限。测试使用模拟 OBS 和转发请求，无需云端凭据。生成的 ZIP 位于 `cloud/liveview/`，已由 Git 忽略。

| 函数 | ZIP | 入口及触发方式 |
| --- | --- | --- |
| `hitanext` | `hita-liveview-dispatch.zip` | 原有 HTTP 函数使用包根目录的 `bootstrap`，也可部署为 Node.js 22.18 事件函数，入口 `index.dispatch` |
| `hitanext-live-sync` | `hita-liveview-timer.zip` | Node.js 22.18 事件函数，入口 `index.sync`，手机通过 APIG HTTPS POST 调用 |
| `hitanext-live-timer` | `hita-liveview-timer.zip` | Node.js 22.18 事件函数，入口 `index.handler`，每分钟执行一次 TIMER |

在华北-北京四、同一个华为云项目下部署这三个函数。发送函数选择一种入口即可。HTTP 启动文件按[华为 HTTP 函数开发指南](https://support.huaweicloud.com/devg-functiongraph/functiongraph_02_0611.html)使用 Node.js 20.15，文件权限为 0755，监听 `127.0.0.1:8000`。请直接上传 ZIP，避免解压重压丢失权限或多套一级目录。

## 真机调试签名

先在开发者中心核对 HITA NEXT 的 APP ID。即使包名相同，其他 APP ID 生成的调试 Profile 也可能缺少 Push Kit 和实况窗权限。申请调试证书时使用原调试密钥对应的 CSR，将证书和当前真机绑定到 HITA NEXT 的调试 Profile。下载后核对生效时间、设备、推送和实况窗授权。

在已配置 DevEco 命令行环境的 PowerShell 中，指定两个文件的绝对路径。签名沿用本机 default 产品的密钥库和口令，证书公钥必须与该密钥库匹配。

```powershell
$env:HITA_DEBUG_CER = 'C:\local\debug.cer'
$env:HITA_DEBUG_P7B = 'C:\local\profile.p7b'
& "$env:DEVECO_HOME/tools/hvigor/bin/hvigorw.bat" --mode module -p product=default -p module=entry@default -p buildMode=debug -p hitaLiveDebug=true --no-daemon assembleHap
```

若不传 `-p hitaLiveDebug=true`，构建仍按工程原有签名配置执行。该参数仅允许用于显式指定的 default/debug。覆盖安装后用 `hdc shell bm dump -n cn.berry.hitanext` 在本机核对 `appIdentifier`。若没有切换到目标 APP ID，暂停调测并检查签名。不要卸载已有应用或清空其数据。切换到正确的 Profile 不会自动配置云端同步地址或授予正式权益。

## 配置发送函数

先部署 `hitanext`，只允许受信任的同步和定时函数调用。无需公开发送函数或为它创建手机访问路由。

| 参数 | 用途 |
| --- | --- |
| `PUSH_PROJECT_ID` | 填 AppGallery Connect 的 Push 项目 ID，与本目录 `index.js` 中的 `PROJECT` 一致。华为云 IAM 的区域项目 ID 另用于下方调用地址 |
| `PUSH_KEY_ID`、`PUSH_SUB_ACCOUNT`、`PUSH_PRIVATE_KEY` | 使用同一项目级服务账号的 `key_id`、`sub_account`、`private_key`。私钥选加密参数 |
| `LIVE_DISPATCH_SECRET` | 同一环境三个函数共用的高强度随机密钥，至少 32 字符。全部选加密参数，客户端不保存此值 |
| `PUSH_TEST_MESSAGE` | 调测显式填写字符串 `true`。仅在正式场景已获批且完成验证后填写字符串 `false` |
| `PUSH_COURSE_UPCOMING_STATUS`、`PUSH_COURSE_ONGOING_STATUS` | 分别填华为认可的课前及上课状态值，须成对配置。两项皆空时仅调测保留纯文字标题兼容路径 |

[华为实况窗场景说明](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/liveview-introduction/)列出了支持 Push Kit 远程创建的课程提醒场景 `SCHEDULE`。发送函数使用 `push-type: 7`，创建、更新、结束的 `operation` 分别为 0、1、2。当前项目的调测消息已在真机展示课前和课中标题。正式环境仍需按[Push Kit 实况窗指南](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/push-update-liveview/)核对场景状态与 `{{status}}` 占位符要求。当前发送函数在正式模式下缺少任一状态值会拒绝创建和更新，切勿自行推测枚举。

## 配置同步与定时函数

两个函数使用相同的下列设置。先将 `LIVE_COURSE_READY` 设为 `false`，完成基础校验后再开启。

单课调测时，将定时函数的执行超时时间设为 **30 秒**。发送函数等待 Push Kit 最长 8 秒，定时函数等待发送函数最长 15 秒，另需时间扫描计划和写回执。若控制台仍为 3 秒，函数可能只写入占用记录就被终止。正式部署前按实际课次数测试耗时和并发，避免一分钟内重复扫描大量未到期计划。

| 参数 | 用途 |
| --- | --- |
| `LIVE_PLAN_BUCKET` | 独立的 OBS 私有桶名，需支持追加写入 |
| `LIVE_OBS_ENDPOINT` | 桶所在区域的 HTTPS 终端节点，按实际桶配置 |
| `LIVE_COURSE_READY` | 仅字符串 `true` 开放课程。关闭后同步函数拒绝新预约、仍接受撤销，定时函数收尾已发送或可能已发送的卡片 |
| `LIVE_DISPATCH_SECRET` | 与发送函数相同 |
| `LIVE_DISPATCH_URL` | 必填。优先使用下方私有 IAM 调用地址，也可显式配置受信任的 HTTPS 转发端点 |

将下方两处 `{project_id}` 替换成同一个华北-北京四 IAM 项目 ID，核对发送函数 URN 属于当前项目、默认分组和 `latest` 版本。不要将真实 IAM 项目 ID 写入源码。当前[华为 Node.js 运行时文档](https://support.huaweicloud.com/devg-functiongraph/functiongraph_02_0501.html)未声明读取当前函数完整 URN 和区域的方法，因此地址须显式配置。系统不会从手机请求、OBS 地址或函数名推断调用目标。

```text
https://functiongraph.cn-north-4.myhuaweicloud.com/v2/{project_id}/fgs/functions/urn:fss:cn-north-4:{project_id}:function:default:hitanext:latest/invocations
```

- 同步及定时函数都要[配置执行委托](https://support.huaweicloud.com/intl/zh-cn/usermanual-functiongraph/functiongraph_01_0920.html)。按[华为 IAM 授权表](https://support.huaweicloud.com/service-authorization-iam5/iam_11_0009.html)授予目标函数的同步调用权限 `functiongraph:function:invokeSync`，并检查相关依赖授权项 `functiongraph:function:invoke`。私有地址使用 `context.getToken()` 获取委托令牌，只通过外层 `X-Auth-Token` 传递。内层 `POST /dispatch` 使用共享密钥鉴权。配置其他 HTTPS 路由时需转发内层授权头及原始请求体，禁止重定向。
- 定时函数需列举 `plans/` 前缀、读取 `plans/`、`bindings/`、`receipts/`、`devices/`，以及创建和追加 `receipts/`。同步函数需读取、创建和追加 `plans/`、`bindings/`、`challenges/`，并可读取兼容旧安装的 `devices/`。禁止公开访问桶或记录完整请求、令牌、密钥和课程明文。
- `challenges/` 生命周期按最后修改时间保留至少一天。现有正式客户端只预约未来 7 天内课程，服务端兼容最长 365 天的旧预约。清理 `plans/` 和 `receipts/` 时须覆盖已接受的最长预约周期及补停窗口，避免先删除撤销状态或发送记录。安装仍使用时保留 `bindings/`。

## 验收与回退

1. 在定时函数控制台运行以下测试事件。它列举当天的一个 OBS 分页并向发送函数提交空对象，预期内层返回 `400 invalid_job`。本次不会产生推送，也不验证 Push 服务账号或终端送达。

   ```json
   {"trigger_type":"HITA_CONFIG_CHECK"}
   ```

   设置未开放时预期返回 `{"storage":"ok","sender":"ok","courseReady":false}`。由于两个函数的委托和变量分别配置，仍须单独验证同步函数。

2. 为 `index.sync` 配置并发布 HTTPS POST 路由。确保 APIG 透传 `Authorization`、JSON 请求体与 Base64 标志，设置合理的请求限流。只有此路由供手机调用。定时函数启用每分钟触发，两个函数的 `LIVE_COURSE_READY` 均设为 `true`。调测保持 `PUSH_TEST_MESSAGE=true`。
3. 在 `entry/src/main/ets/feature/timetable/data/CloudLiveReminders.ets` 给调试构建配置 `LIVE_DEMO_SYNC_URL`，正式构建单独配置 `LIVE_SYNC_URL`。地址需使用不同的 HTTPS 域名或路径，包含实际路由路径，不带查询参数。当前构建地址为空或两个地址相同时停用云端同步。
4. 在调试设备上启动“实况窗测试课程”。首次在线注册时，手机发起 `enroll`，仅持有对应 Push Token 的设备能收到一次性挑战并在 10 分钟内 `confirm`。未绑定返回 `202 awaiting_device`，绑定成功返回 `200 registered`。在收到 `200 saved` 后退出应用，检查课前倒计时、两阶段辅助图片和文案。测试课设在 3 分钟后开始，提前 2 分钟提醒，课长 3 分钟，预期在开课 3 分钟后提前撤下。
5. 另用一堂超过 5 分钟的虚构课程，验证开课 5 分钟后撤下，不显示下课时间或结束文案。让定时器首次扫描时已过截止，确认不会补发。展示后测试断网、恢复联网和取消预约，记录实际撤下时刻。
6. 回退时先关闭同步和定时函数的课程开关，保留定时器直至已显示的卡片收尾。已撤销的 ID 不能重新开启，恢复时应重新预约并分配新 ID。

## 投递与排查

受理成功的实况窗测试消息会在私有回执中保留华为返回的有效 `requestId`。在[测试消息分析](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/push-message-analysis/)中配合本机当前的推送标识查询。回执不保存推送标识、厂商原始消息或请求头。正式消息和设备验证消息不会附带追踪编号。

只有 `phase` 和 `until` 表示函数曾尝试发送，无法据此断定送达。若有 `code`，可按错误码排查。标记 `rejected: true` 的明确未发出请求会退避重试。结果不明时保留原活动 ID，不重复发送同阶段的创建消息。勿在排查期间清空未结束课次的回执。

每节课的计划保存在 `plans/<开始时间的 UTC 日期>/<安装标识>/<activityId>.json`。客户端以毫秒时间戳提交 `start`、`end`，提前量 `leadMinutes` 用分钟。改期时撤销原计划并使用新 ID。重复请求同一个撤销后的计划会返回 `409 reservation_cancelled`。定时器按 UTC 日期前缀扫描，跨天时再读取相邻日期。每次发送前先向 `receipts/` 追加短时占用记录。

定时函数和发送函数独立计算截止时间 `min(start + 300000, end)`。开课后、截止前才首次触发时，直接创建“上课中”卡片。截止后，只对已发送或可能已发送的卡片补发结束操作。定时器每分钟扫描一次，整分钟课表建议在每分钟的第 0 秒触发。实际撤下时刻受扫描时间和网络影响。验证时对照手机系统时间、实况窗 ID、卡片文案和服务端回执。注意桌面卡片等系统任务可能重新拉起应用进程，需分别记录三个阶段触发时的进程状态。

创建和更新消息的 `pushOptions.ttl` 最多 60 秒，并限制在当前阶段剩余的整秒数内。结束消息设置 `keepTime = 0`，离线缓存最多 4 小时且不晚于截止后 4 小时。Push Kit 的 [ttl](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/push-scenariozed-api-request-param/#pushoptions) 只控制消息离线缓存，已显示的卡片仍需收到结束操作。手机断网时无法保证按秒撤下。端侧创建的卡片另可用 [PrimaryData.aliveTime](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/liveview-faq-3/) 限制最长存活时间，当前远程请求参数表未列出该字段。

结束操作超时或丢失回执时，可在占用期届满后补停，连续结果不明时最多尝试 3 次。结束已受理后不再重试。创建或更新结果不明时只推进后续阶段，避免第二次创建。明确未发出的请求最多退避 5 分钟。登记挑战遇到明确的 IAM 拒绝时可在 1 分钟后重试，投递结果不明时仍保留 31 分钟冷却。

| 现象 | 核查项 |
| --- | --- |
| `dispatch_unconfigured` | 缺少 `LIVE_DISPATCH_URL`、格式无效、地址中的项目或区域不一致 |
| `dispatch_token_missing` | 执行委托未绑定或未返回可用的 `getToken()` |
| `dispatch_unauthorized` / `dispatch_forbidden` | [同步执行函数 API](https://support.huaweicloud.com/api-functiongraph/functiongraph_06_0125.html) 外层返回 401 / 403，分别检查 IAM 认证及目标函数调用权限 |
| `dispatch_secret_mismatch` / `sender check HTTP 403` | 发送函数内层鉴权失败，核对三个函数的共享密钥 |
| `scene_unavailable` | 同步函数未启用课程，或请求为考试等未开放场景 |
| `accepted: true` 但没有卡片 | Push Kit 已受理。检查设备对应的 Token、系统实况窗开关、场景权益、网络和过期时间。可在开发者中心测试消息分析中核对投递历程 |
