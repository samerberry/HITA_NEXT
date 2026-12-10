# HITA NEXT 实况窗云端配置

`hitanext` 是 FunctionGraph HTTP 函数，入口为平台已有的 `bootstrap`，运行 `index.js` 并监听 `127.0.0.1:8000`。`GET /health` 只检查进程是否可达。`POST /dispatch` 由定时函数调用，成功响应 `{"accepted":true}` 表示 Push Kit 已受理。终端展示要另外验收。

| `hitanext` 环境变量 | 配置 |
| --- | --- |
| `PUSH_PROJECT_ID` | 开发者中心 HitaNEXT 项目 `101653523865203482` |
| `PUSH_KEY_ID`、`PUSH_SUB_ACCOUNT`、`PUSH_PRIVATE_KEY` | 同一个项目级服务账号的 `key_id`、`sub_account`、`private_key`。私钥选加密参数 |
| `LIVE_DISPATCH_SECRET` | 定时函数与发送函数共用的高强度随机密钥，两个函数均选加密参数 |
| `PUSH_TEST_MESSAGE` | 调测用 `true`，正式推送用 `false` |
| `PUSH_COURSE_UPCOMING_STATUS`、`PUSH_COURSE_ONGOING_STATUS` | 华为对 `SCHEDULE` 云端创建、更新认可的课程状态值 |
| `PUSH_EXAM_UPCOMING_STATUS`、`PUSH_EXAM_ONGOING_STATUS` | 确认考试属已获批场景后，填写该场景认可的状态值 |

`status` 对应消息中的 `{{status}}`。华为的远程创建指南支持 `SCHEDULE`，公开 REST 状态表尚未列出课程状态枚举。课程测试消息在未配置状态时使用文字标题，已在 HITA 进程退出的真机上验证课前卡片送达。正式消息及考试消息仍需配置对应状态。请求使用 `push-type: 7`，创建、更新、结束的 `operation` 分别为 0、1、2。

联调时可在开发者中心「推送服务 → 测试消息分析（Beta）」用本次 `requestId` 和当前安装的 Token 查看投递历程。若显示「Token在当前终端用户下不存在」，在手机当前用户下启动 HITA，让它重新向华为注册，再使用本次安装的 Token 核对。仅注册 Token 不会上传课表或预约发送时间。

## 定时函数

1. `hitanext-live-timer` 使用 Node.js 22.18，部署 `hita-liveview-timer.zip`，入口为 `index.handler`。包内包含 OBS SDK。
2. 为定时函数的委托授予列出私有 OBS 桶 `plans/`、读取 `plans/`、`bindings/`、`receipts/`、`devices/` 及追加 `receipts/` 的权限。`devices/` 用于兼容旧设备。首次追加会创建回执对象。
3. 配置 `LIVE_PLAN_BUCKET`、`LIVE_OBS_ENDPOINT`、`LIVE_DISPATCH_URL` 和加密的 `LIVE_DISPATCH_SECRET`。北京一的 OBS 端点为 `https://obs.cn-north-1.myhuaweicloud.com`。发送地址使用经过验证的 HTTPS 路由，其后端路径应为 `/dispatch`，并将 `Authorization` 传给函数。如果网关另行要求 IAM 或 APP 签名，须在调用端接入相应认证。
4. 为事件函数添加每分钟执行一次的定时触发器。真实交付时间受定时器启动与推送传输延迟影响。首次验收用调试设备和虚构课表。

## 提醒计划

`hitanext-live-sync` 使用同一部署包，入口为 `index.sync`。为它配置 HTTPS POST 路由，验证网关会透传 `Authorization` 并使用网关限流。环境变量包括 `LIVE_PLAN_BUCKET`、`LIVE_OBS_ENDPOINT`、`LIVE_DISPATCH_URL` 和加密的 `LIVE_DISPATCH_SECRET`。同步函数需要读取和追加 `plans/`、`challenges/`、`bindings/`，以及读取兼容旧设备记录的 `devices/`。私有桶须支持 OBS 追加写入。为 `challenges/` 设置按最后修改时间过期的生命周期规则，保留至少一天。`plans/` 可能包含一年内的预约，`bindings/` 供现有安装持续使用。

设备首次启用云端同步时，会生成本机安装凭证并通过 `enroll` 提交 Push Token。函数通过 Push Kit 向该设备发送一次性挑战；设备收到后通过 `confirm` 回传，函数核对安装凭证、Token 和挑战有效期后记录绑定。待注册设备需要先在线完成这次交互。预约请求使用安装凭证作为 Bearer 认证，发送时函数从设备绑定中读取目标 Token。

只有确认场景获批、状态值有效并完成端到端验收后，才给正式部署设置 `LIVE_COURSE_READY=true` 或 `LIVE_EXAM_READY=true`。调试部署可对已确认参数的场景单独开放用于验收。客户端在 `CloudLiveReminders.ets` 的 `LIVE_SYNC_URL` 配置对应同步路由，留空时只运行本地提醒。

每个预约对象对应一次课程或考试，路径为 `plans/<开始时间的 UTC 日期>/<安装标识>/<activityId>.json`。同一设备上的不同场次需要不同的正整数 `activityId`，同一场次的创建、更新、结束共用这个 ID。与本地实况窗同时使用时，应用和云端还需协调归属，避免两个 ID 同时展示同一节课。

```json
{
  "enabled": true,
  "kind": "course",
  "activityId": 210001,
  "start": 1796774400000,
  "end": 1796777100000,
  "leadMinutes": 15,
  "name": "示例课程",
  "place": "示例教室"
}
```

时间使用毫秒时间戳，`kind` 取 `course` 或 `exam`，提前量跟随对应提醒开关的设置。独立实况窗开关或对应提醒关闭后，计划写入端将原预约置为 `enabled: false` 并保留至处理完毕。变更场次时撤销旧预约并分配新的活动 ID。`receipts/` 保存各阶段的发送结果和短时占用记录，使重复的定时事件可以从上一次进度继续。

手机在取得用户同意后上传与撤销预约。同步接口被重复调用时会核对原预约，同一活动 ID 的撤销为终态，网络中延迟的开启请求会得到 `409 reservation_cancelled`。退出应用后的到点创建、阶段更新和撤下需要实机分别验收。
