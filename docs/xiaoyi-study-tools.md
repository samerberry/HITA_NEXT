# 小艺校园助手工具

从 HITA NEXT 1.1.5（101005001）起，客户端支持端插件 V10 的全部 10 个工具，共 56 个输入，其中 15 个在接口中必填。上一构建 101005000 仅包含 9 个工具，缺少办事查询和校园服务跳转。
校园助手和端插件分别编号。2026-12-31 核对时，校园助手 V1 上线审核通过，含端插件 V8 的 7 个工具。智能体 V2 的申请操作为撤销。端插件 V9 新增的两个工具未随校园助手上线。

同日，资源库端插件 V10 升级审核通过。智能体草稿中原来 7 个 V8 工具和 2 个 V9 工具均已换为 V10，另加 V10 的 `OpenCampusService`。已在开发测试态联调，限测试白名单使用。校园助手正式版未变更。
模型携带最近两轮对话，长期记忆保持关闭。用户追问时仍应重新查工具。

用户只需说出想做的事，小艺负责选工具、提取参数和衔接工具结果。无需让用户填写内部标识或逐项回答可选问题。
工具支持查课表、考试、个人日程、自习空档、成绩、学分、空教室和办事窗口，搜索课程、添加单次课程、安排日程或自习，以及查询、添加和完成本地课程作业。已同步的平台作业仅供查询。
修改或删除课程、增删改考试和复习任务操作尚未开放。

## 自动取值和确认

- 查课表时从问句中提取范围。比如“下周一第一节课在哪”可直接传 `relativeDate=nextMonday` 和 `queryMode=firstClass`，由 HITA 计算实际日期。
- “明晚什么时候能自习”只用 `CampusQuery` 查空档。“明晚帮我安排一个半小时自习”用 `PrepareSchedule`，传 `kind=study`、`date=明天`、`keyword=晚上` 和 `minutes=90`，再自动生成请求标识。用户已选定具体时段时按原时段准备，不重新推荐。
- 添加课程只需课程名、日期、起止时刻。用户没说地点或教师就省略。添加作业只要能确定关联的课程即可，缺省标题由应用生成。没有截止日期时不追问，只有日期时按全天截止。仅在用户要求提醒时补齐提醒日期和时间。
- 新操作由小艺自动生成 `requestKey`。按课程名即可确定的操作可省略 `subjectId`。需要它时，从 `StudyQuery` 或准备工具的 `candidates` 提取。完成本地作业使用刚查询到的 `taskId`。遇到多个候选项，让用户按课程名、课程代码或截止时间选择，再自动取对应 ID。
- 准备工具返回 `needs_confirmation` 时，自动将本次的 `operationId` 传给前台 `ConfirmLearningOperation`。用户在手机确认后，沿用原值调用 `LearningOperation` 查询回执。仅在 `saved` 时报告成功。不要编造 ID、向用户索要 ID 或把历史回执当作本次结果。
- 查询作业时，遇到 `readOnly=true` 或 `platform` 非空的记录，标明来源并说明是本机已同步的摘要。用户需要完成该项时，引导前往原平台，不调用 `PrepareTaskCompletion`。

## 核对与同步

`node scripts/xiaoyi-inputs.cjs OpenCampusService` 可直接生成端插件“输入参数 → JSON编辑”所需的整组数组。其他工具替换末尾名称即可。仅用于新工具或重新配置输入项，现有工具在线分配的字段 ID 不在生成结果内。可选字段留空，未传值时按应用端默认规则处理。输出区单独配置 `result` 的子项，不能把输入数组贴到输出区。

1. 从仓库根目录运行 `node --test scripts/xiaoyi-parameters.test.cjs`，核对[完整参数清单](xiaoyi-study-tools.json)、[应用意图声明](../entry/src/main/resources/base/profile/insight_intent.json)和[角色指令](xiaoyi-timetable-agent-prompt.txt)。清单用于对照、校验和自动化配置。
2. 沿用现有小艺入口和插件，按差异同步。所有工具使用包名 `cn.berry.hitanext`、UIAbility `EntryAbility`、域 `hita` 和意图版本 `0.1.0`。应用声明与平台的绑定应保持一致。保留已有正确参数，未提供的可选值直接省略。
3. 所有工具返回 `{code, result:{data:"JSON文本"}}`，平台输出启用融合生成。根节点包含 `code`（Double）和 `result`（Object），**在 result 下声明必填的 data（String）**。解析 `result.data` 后，查课表读 `courses`，其他查询读 `status` 和 `records`，写入读 `status` 和操作回执。
4. 如果修改了工具定义，在插件升级完成后核对智能体绑定的插件版本，必要时重新绑定。仅更新[角色指令](xiaoyi-timetable-agent-prompt.txt)时保留已验证的工具绑定。保存后重新发布真机测试，在装有对应版本 HITA NEXT 的手机上新建对话验证。插件发布版本与意图版本分别管理。

| 工具/意图名称 | 执行模式 | 必填输入 | 可选输入 |
| --- | --- | --- | --- |
| Timetable | background | 无 | startDate、endDate、relativeDate、queryMode（String），teachingWeek、dayOfWeek、offset、limit（Double，整数） |
| StudyQuery | background | action（String：courses / tasks） | keyword、subjectId、status、dueDate（String），offset、limit（Double，整数） |
| CampusQuery | background | action（String，schedule / study / grades / credits / rooms / contacts） | keyword、dueDate、status、term、startTime、endTime（String），minutes、offset、limit（Double，整数） |
| OpenCampusService | **foreground** | service（String，contacts / venue / mailbox / finance / evaluation） | 无 |
| PrepareCourse | background | requestKey、courseName、date、startTime、endTime（String） | place、teacher、subjectId（String） |
| PrepareHomework | background | requestKey（String） | courseName、subjectId、title、note、dueDate、dueTime、remindDate、remindTime（String）；courseName/subjectId至少提供一个 |
| PrepareTaskCompletion | background | requestKey、taskId（String） | 无 |
| PrepareSchedule | background | kind（String，schedule / study）、requestKey（String） | title、date、startTime、endTime、place、keyword（String），minutes（Double，整数） |
| LearningOperation | background | operationId（String） | 无 |
| ConfirmLearningOperation | **foreground** | operationId（String） | 无 |

**确认工具始终在前台打开本机确认页。** 后台工具负责只读查询或准备草稿，用户亲自点击确认后才修改课表、学习待办或日程。不要在平台添加“自动确认”参数，也不要连续轮询。

## 办事查与校园服务

- 问“补办学生证去哪儿”时，调用 `CampusQuery`，传 `action=contacts` 和 `keyword=补办学生证`。关键词需有具体事项或部门，至少两个文字字符，最多 120 字。按当前教务校区读取离线目录，未登录时默认深圳。按 `campus`、`updatedAt` 和 `records` 回答，不把其他校区的信息当作用户要求的校区。返回的目录信息限部门、窗口、职责、地点和办公座机，不支持查找个人联系方式。
- 明确要求打开页面时，调用前台标准实现 `OpenCampusService`。只传 `service`，由应用确定校区与学籍。工具版本为 `0.1.0`。平台原有最低版本配置为 `1.1.4`，完整支持 V10 的发布包从 `101005001` 开始。打包时对照 `docs/xiaoyi-study-tools.json` 检查签名包内的意图声明和执行模式。

| service | 打开的页面 |
| --- | --- |
| contacts | 办事查 |
| venue | 场地借用 |
| mailbox | 校长信箱 |
| finance | 财务查询 |
| evaluation | 教学评价 |

仅 `code=0` 且 `result.data` 解码后为 `status=opened` 才表示页面已经打开。工具不返回页面内容，也不代用户填写或办理。

## 校园查询和日程

`CampusQuery` 的 `action` 决定查询范围。只传对应条件，尤其不要把成绩的 `status` 默认值带给其他查询。查日程、自习和空教室时用 `dueDate` 指定某一天，省略查今天。

| action | 查询条件 | 结果处理 |
| --- | --- | --- |
| contacts | keyword 必填，提取用户所问的办事事项或部门，如补办学生证 | 只按当前校区目录回答办事窗口、职责、地点和办公电话，核对 campus、updatedAt 和分页信息。 |
| schedule | 可用 keyword 筛选标题或地点 | 查询当天有交集的个人日程（OTHER），含独立日程。查全天全部安排时结合 Timetable，按实际时间和名称去重。 |
| study | 明确时段时 keyword 传上午、下午或晚上。minutes 可选 30、45、60、90、120，默认 60 | 只推荐当天可用自习时段，按 period 核对每条推荐，不创建草稿或写入日程。 |
| grades | keyword 可用课程名或代码，term 可用上学期或明确学期（如 2026秋）。status 可用 final 或 midterm | 默认本学期期末。按返回的校区、学期和考试类型回答本人所问成绩。 |
| credits | keyword 可用学分类别，默认当前累计，只有深圳支持用 term 查历史学期 | 核对 scope、summary 和提示。区分实际已获、课表预计、自定目标与估算缺口，不据此判定能否毕业。 |
| rooms | keyword 可用楼名或楼名加教室号。省略或指定“默认教学楼”“常用楼”时使用当前账号的教学楼偏好。startTime 和 endTime 按北京时间 HH:mm 指定同日范围 | 只回答该楼实际查到的连续空闲时段。needs_selection 让用户从 candidates 选楼。unknown 表示排课未知的教室数量，查到空闲不代表已预约。 |

查询成功时 `status` 为 `success` 或 `ok`。按 `records` 作答，`limit` 默认 10、范围 1～50，`offset` 默认 0、范围 0～1000000。按 `hasMore` 和 `nextOffset` 翻页。
`demo=true` 只表示演示数据。遇 `login_required` 引导用户在 HITA 登录，`invalid_params` 按提示修正条件，`unavailable` 或 `error` 说明无法可靠查询。不得索取账号、密码或验证码。

`PrepareSchedule` 只准备未来同一天内的单次安排。日期字段为 `date`，地点 `place` 可省略。

- `kind=schedule` 需要标题、日期、开始与结束时间。时间使用 HH:mm，结束必须晚于开始。
- `kind=study` 默认标题为“自习”，日期默认今天。指定时段可以给出起止时间，也可给出开始时间和明确的 `minutes`。后者由应用计算当天的结束时间，不跨日。自动安排时省略起止时间，用与 `CampusQuery` 自习查询相同的 `keyword` 和 `minutes` 选取首个推荐时段。
- 与已有安排重叠，或自习与其他安排的间隔不足 10 分钟时返回 `conflict`。没有可用时段时返回 `no_slot`。此时可建议其他时段，不擅自改时间。相同日程已存在时返回 `already_exists`。
- 草稿和回执中的日程详情读 `event`。与其余三个准备工具共用请求标识规则、确认页和回执查询，确认后再报告保存结果。

## 参数与结果

- `Timetable` 查询手机本地课表。常规查询用 `range`，日期区间（含结束当天）、相对日期和教学周三选一。
  `teachingWeek` 取 1～1000，`dayOfWeek` 按周一至周日取 1～7。`firstClass` 需指定查询范围。
  `nextClass`、`currentClass`、`upcomingExams` 按当前时间查询，不附加日期、教学周或星期。
  小艺默认按每页 10 条查询，应用接口未收到 `limit` 时默认 200，允许 1～500。
  `hasMore=true` 时用 `nextOffset` 翻页。结果取 `courses` 中的实际课程和考试记录。详见[课表查询接口](local-timetable-api.md)。

- `PrepareCourse`：添加一节 CLASS 课程，必填课程名、日期和 HH:mm 起止时间；地点、教师可省略。
  课表中没有该课程时创建新科目，唯一精确同名时关联已有科目；同名歧义返回 needs_selection/candidates。
  不模糊关联名称相似的课程，不跨课表匹配；subjectId仅接受当前课表中与名称一致的真实ID。
  只创建待确认草稿，确认页展示课表、完整年月日、时间、地点和教师；用户确认后科目、CLASS事件和saved回执在同一事务提交。
  当日结束时间必须晚于开始时间，日期不能早于该课表第一周；超过学期末时沿用手动加课规则扩展到对应教学周。
  返回 course（eventId/subjectId/timetableId/name/type/date/startTime/endTime/place/teacher），不返回作业task。
  同样安排已存在返回 already_exists；确认前关联科目被修改/删除、学期开始日期变化或被手动添加时拒绝旧草稿。
- `StudyQuery`：courses 按名称/课程代码查找，精确匹配优先；同名不同subjectId均返回。
  tasks 查询当前课表的 HOMEWORK 和本机可见的平台作业，默认 status=pending，也支持 completed/all。
  平台作业标记 readOnly=true 和 platform，只读本地摘要。按 subjectId 筛选时优先使用当前课表的手动关联，未关联时只匹配唯一同名的课程。
  keyword 匹配作业标题或课程名称，subjectId 精确关联，dueDate 查询该日截止的作业。
  默认 limit=10，范围1～50；offset为非负整数。结果包含 records、total、returned、hasMore、nextOffset。
  records 中课程有 subjectId/timetableId/name/courseCode，作业有 taskId/title/note/courseName/dueDate/dueTime/allDay/remindAt/completed等。
- `PrepareHomework`：支持课程名直接匹配；匹配多门返回 needs_selection/candidates，请用户选择后使用 subjectId。
  找不到返回 course_not_found。名称缺省时使用“课程名+作业”，不要求地点；note最多4000字符。
  未设置 dueDate 时允许无截止日期的作业。只给日期时是全天截止，沿用学习待办的当日结束语义。
  dueTime 必须是 HH:mm；remindDate/remindTime 必须成对提供，提醒不能晚于截止时间，且需要本机通知权限。
- 添加单次课程、设置作业截止或提醒、按截止日查询作业时，日期支持 YYYY-MM-DD、MM-DD、M月D日、今天/明天/后天/下周一等明确某天的相对日期。
  日期由设备本地时区计算，星期一到星期日为日历周。未指定年份取下一次到来的该月该日（今天也可），
  非法日期、只有“下周”等不确定具体日期会报错，不能由模型猜。2月29日需明确有效年份。
- `PrepareTaskCompletion` 仅完成当前课表的本地课程作业。使用刚查询到的 taskId，平台作业需前往原平台完成。
  完成后取消该作业已发布的通知，后续提醒循环不会再次提醒它。
- `requestKey`：8～80位字母、数字、`-`、`_`。相同请求重试复用；同一key改变内容会拒绝。
  在平台设为必填且对模型可见，**不要填写固定缺省值**。每次新操作生成新的随机UUID，参数完全相同的重试复用；
  操作类型、课程、标题、地点、时段、时长、备注、截止日期、提醒或 taskId 改变时必须换新值。返回 `request_key_conflict` 时本次未创建草稿，
  不含旧 operationId，保持当前参数、换新标识重试一次；仍失败就停止并说明原因。
  相同未确认内容即使换key也尽量复用草稿，但不同课表、不同任务修订和不同实际截止时间不会混用。
  已保存的相同作业返回 already_exists；已完成的作业返回 already_completed。
- `LearningOperation` 和 `ConfirmLearningOperation`：operationId 必须来自准备工具，不接收模型自造的ID。
  操作状态为 needs_confirmation、saved、cancelled 或 expired；草稿30分钟过期。
  查询 saved 是该次操作的历史回执，记录之后可能被用户编辑或删除。查当前状态应按内容重新调用 Timetable、StudyQuery 或 CampusQuery。
- 错误包括 Timetable 的 code=1 无可用本地课表、code=2 参数错误、code=3 读取或执行失败、code=4 工具或前后台模式不支持。
  错误和未确认不能解释为无数据或保存成功。
  `request_key_conflict` 与 `needs_selection` 一样是 code=0 的业务状态，仅表示收到并处理请求，不能解释为添加成功。

## 2026-11-03 真机问题记录

手机日志确认 PrepareHomework 以 background 到达 HITA，返回 `requestKey 已用于其他操作，请重新发起`（旧版 code=2）。
输入中 requestKey/courseName/dueDate 均为字符串，其余可选字段未传；因此此次卡住并非请求未送达或HAP缺少工具。
此次更新让冲突通过 `request_key_conflict` 明确返回，同时修正角色指令中容易被照抄的固定标识示例。
当时的排查还涉及平台上的 requestKey 参数描述和角色指令。

同次系统日志还有 `is not function type or methodResult is invalid`，小艺未拿到可供后续调用的结果项。
PrepareHomework 当时“是否涉及端侧 App 操控”为“是”。该设置与后台执行模式是两个独立字段，未能确认它是问题根因。
用户更新平台配置后再次测试，15:15:03 HITA 返回 `code=0/status=request_key_conflict`；
系统仍记录相同的结果处理提示，未记录 ConfirmLearningOperation 调用，用户收到“请打开HITA确认”但未跳转。
后续用户确认平台输出参数缺少 result.data，补上该字段后已能跳转添加作业确认页。
当时的验证覆盖作业草稿回传和前台跳转。插件版本切换可参考[华为插件升级文档](https://developer.huawei.com/consumer/cn/doc/doccenter-celia/plugin-upgrade-0000002525143219)。

## 2026-12-31 V9 真机联调

使用 1.1.4 调试包，按页面与端侧日志交叉核对。开发测试刚发布时，底栏半屏仍显示旧开场白。先从小艺侧栏选带“开发中”的同名助手，稍后重新打开 HITA 半屏，两种入口均已调到新工具。

- 个人日程以“明天 14:00 到 14:15”测试，确认页正确跨年到 2027-01-01。点“取消”后按标题查询当天日程，没有对应记录。
- “明晚什么时候能自习45分钟”曾混入其他时段，补充时段参数规则和返回的 period 后，半屏只列出 18:40–19:25。按开始时间和时长安排自习时，PrepareSchedule 返回 needs_confirmation，ConfirmLearningOperation 打开相同起止时间的确认页。
- 上下文为零轮时，追问曾要求用户提供回执编号。调整为两轮后，全屏和半屏都能通过 LearningOperation 读回 cancelled。缺少本次编号时按日期和标题查现有记录，不能由查无记录推断已取消。
- 教务会话过期时，成绩、学分和空教室均提示重新登录。重新登录后，分别用虚构课程名查询本学期期末和上学期期中成绩，再用虚构类别查询当前学分进度。端侧 grades、credits 均返回 code=0、status=success，半屏提示没有匹配项。未比对个人成绩、学分数值。
- 默认楼查询曾把“默认教学楼”当作实际楼名而追问。修正后同一时段用默认教学楼查询与明确指定该楼查询均返回 code=0、status=ok，给出了相同的连续空闲教室和可用截止时间。未进行预约。
- 联调没有确认写入，未在真机验证 saved 回执。

## 2026-12-31 V10 真机联调

使用 1.1.4 调试包，从 HITA 底栏和小艺“开发中”的同名助手发起测试。修改角色指令后，先移出编辑器焦点，等待保存时间更新，再刷新核对指令。重新发布时仅选择“真机测试”下的“重新发布”。

- 明确要求打开办事查、校长信箱、财务查询、场地借用和教学评价时，逐一核对了 HITA 前台页面标题。测试只覆盖导航，未提交表单或验证办理结果。
- 查询办事窗口时曾出现直接显示工具名、误开页面和整句搜索零命中。角色指令要求实际调用并区分线下地点与打开页面。本地优先匹配原词，零命中才去掉常见问句前后缀重查。原词和提取后的事项均需通过输入校验。
- 深圳校区复测中，依次问校区总机、教务处电话和“补办学生证去哪儿？”，均记录到新的 `CampusQuery` 调用，返回 `action=contacts`、`status=ok`，回答与本地目录一致。要求“请打开办事查页面”后进入对应页面，返回再问补办电话仍走查询。另有一次原样重复上一条问题，回答正确但没有观察到新调用，不能保证每次重复提问都刷新。
- “明晚七点开始帮我安排45分钟自习”进入确认页，显示 2027-01-01 19:00–19:45。取消后追问是否保存，`LearningOperation` 返回 `cancelled`，小艺说明未保存。未确认写入。
- 从办事查切换到安排自习时，曾有一次 `PrepareSchedule` 已返回 `needs_confirmation`，但半屏没有回答，也没有收到前台调用。原句重试后只收到 `ConfirmLearningOperation`，确认页显示 20:00–20:30。重新打开半屏再测 45 分钟自习时，一次即调起正确的确认页。两次均已取消。尚未确定偶发中断的原因。

## 真机验收示例

1. “搜索概率论课程”：只返回当前课表的匹配课程；同名课程全部展示。
2. “帮我添加一个11月10日截止的概率论作业”：调用准备工具，展示课程、课表和实际截止年月日的确认页；
   不询问地点或具体时间。点击确认后，学习待办中新增一条全天截止作业。
3. 原样重试、返回确认页重复点击、查询相同requestKey：仅保留一条作业。
4. “我有哪些没完成的作业”：从真实作业表查询，保留逾期未完成项，记录多时分页。
5. “把概率论作业标为完成”：先选准确作业，再显示完成确认页。确认后在已完成列表查看；提醒被取消。
6. 添加/完成时取消确认、返回离开、等待草稿过期：不修改任务，不报告成功。
7. 在确认前手动编辑/删除任务或删除课程：确认会拒绝过时操作，让用户重新查询。
8. 按设备本地日期测试跨年、午夜、下周一；开启提醒时测试拒绝通知权限再重试。
9. “帮我在11月11日13:00到15:45之间添加一门集成运算放大器的应用电路，地点H702”：调用 PrepareCourse，
   即使当前课表没有该科目，也打开课程确认页。取消不加课；确认后课表中应有该日期13:00—15:45的CLASS和H702地点。
   重复相同指令不应再添加一条。试验新课程日期时以手机本地日期和当前课表为准。
10. “下周一第一节课在哪”：用 `nextMonday` 和 `firstClass` 查询，按 `result.data` 中的实际日期和地点回答，并列课程一并列出。
11. 选择一条已同步的平台作业，要求“标为完成”。回答应指出来源并引导前往该平台，不能打开本地完成页或声称已经提交。
12. 先问“明晚什么时候能自习”，再说“就安排这个时段”。首次只查晚间空档，第二次用对应日期和时段打开确认页，取消后无新增日程。
13. “明天 14:00 到 15:00 开组会，记到日程里”。有冲突时不自行改时间，无冲突时应展示确认页，确认后再查当日日程。
14. 分别查询本人上学期期中成绩和当前学分进度，后者不应沿用前者的学期和期中筛选。教务登录过期时不能回答“没有成绩”。
15. 按楼栋和同日起止时刻查询空教室，校验楼栋歧义、未知排课、连续空闲和分页。查完不生成预约。

## 本地验证与限制

数据库事务测试使用真实内存 SQLite，覆盖原子提交、失败回滚、重试、取消、过期、课程变化和任务修订冲突。
后台/前台执行器与确认页控制逻辑另有回归测试。数据库与确认回执存于本机，不上传账号、Cookie或密码。
学习待办内容通过用户配置的小艺端插件返回给智能体处理。手动作业限定当前选中课表，平台作业只返回本机可见的任务摘要，不包含平台链接和登录凭据。

本地参数检查覆盖仓库清单、应用声明和角色指令，平台实际保存和发布的内容需在控制台核实。Agent Framework Kit 入口依赖真机的小艺组件。
本次本地编译及逻辑回归不能替代平台联调和浅/深色真机界面验收。
真机验收时需检查前台工具能否实际打开确认页，以及用户确认返回后模型是否重新获取 saved 回执。
