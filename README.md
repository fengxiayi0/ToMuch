# ToMuch（原群岛 / Archipelago）

抖音 + B站 + 斗鱼 聚合客户端，HarmonyOS 优先并已补 Android 端，非官方接口，只产出安装包、不上架应用商店。

> 项目知识（一句话事实）：[docs/knowledge/README.md](<docs/knowledge/README.md>)；项目经验（详细案例/手册）：[docs/experience/README.md](<docs/experience/README.md>)  
> 当前阶段：Phase 0 spike 已跑通「Flutter-OH + Rust bridge + B站/抖音统一视频流/私信流 + 互动提醒 + 评论/点赞/关注 + 直播与弹幕 + 清屏模式 + 视频观看统计 + 设置/画质/来源偏好 + 全局暗色玻璃 UI」。  
> 2026-12-24 增量：斗鱼扫码登录与直播、三端聚合搜索（人物优先）、直播「我的关注」、播放器长按分区/设置菜单/速度与自动下一个、互动提醒与预加载队列持久化；限制与验收记录见 [docs/requirements/需求-Bug-体验问题总表.xlsx](<docs/requirements/需求-Bug-体验问题总表.xlsx>)；验证截图、日志和安装包等产物仅保存在本地 `artifacts/`，不入库。  
> 2026-12-24 后续直接反馈：B站/抖音比例控制与「陌生模式」（按 UX-010 收敛到长按播放设置与我的-设置，视频页仅保留搜索）、评论区浮层/底部安全区/点击评论直接回复修复、我的关注跨平台交叉混排、字节级双池视频缓存（未看/已看各 200MB）、首 10s 预热、离线冷启动播放、冷启动直链缓存复用与预加载首帧 seek、抖音 feed 多页缓冲供给、进度条底栏避让、双击点赞与乐观红心动画、滑回刚看视频 controller 复用、搜索人物/视频/直播筛选、最近搜索历史与综合/最新/热度排序、分享给 B站/抖音好友、直播间退出与路由覆盖资源释放、直播间沉浸全屏与弹幕开关、扫码 2046 明确提示、评论区点击视频返回、搜索结果按平台查看更多、直播关注定时器按前后台启停、视频页横屏全屏与 3 秒沉浸控制层、B站/斗鱼/抖音官方网页登录、相机扫码授权入口、B站 TV APP 凭证、DFX 基线、私聊富消息类型与未知消息占位/系统撤回识别、统一私信列表未读本地清除与抖音 mark_read 真实 badge；逐项状态见同一 Excel。  
> Android 端：见 [docs/android-port.md](<docs/android-port.md>)，安装包 `artifacts/tomuch-android-release.apk`。  
> 事项总表（Excel）：[docs/requirements/需求-Bug-体验问题总表.xlsx](<docs/requirements/需求-Bug-体验问题总表.xlsx>)

## 当前能跑什么

- HarmonyOS 真机（HUAWEI Mate XTs，API 26）安装/启动。
- Android：官方 Flutter 3.50.4 + NDK 28.2 构建，已产出 arm64 release APK，并在 Android 15 arm64 模拟器上验证首页/搜索/直播/消息/B站与抖音聊天。
- Flutter UI 4 个 tab：首页 / 直播 / 消息 / 我的；搜索入口在首页右上角。
- 首页 dy 式竖滑 feed：默认「综合」混发，B站/抖音推荐按来源交替插入；每条视频作者行带来源角标。来源选择已从首页顶部迁到「我的 → 设置」，默认「综合」，同时作为直播页默认筛选。全屏上下滑、自动播放、右侧互动栏、底部标题/作者。
  - B站：首页推荐流，登录态个性化，每批 30 条，按 bvid 去重并预取下一批。
  - 抖音：Web 推荐流，登录态 Cookie（未登录才用匿名访客 Cookie）+ a_bogus + x-secsdk-web-signature；播放地址 302 解析成直链后交给 `video_player_ohos`。
  - 视频全屏延伸到状态栏和底栏下方；横屏视频按原始比例居中显示，剩余区域用封面的模糊背景填充（不再裁成竖屏），竖屏仍铺满。
  - 视频顶部不再铺整屏压暗渐变；只有底部 230px 的文字区保留一层透明到 42% 黑的轻微渐变，标题/作者文字加阴影保证可读，视频主体亮度恢复。
  - 双指捏合（放大）进入清屏模式：隐藏顶部倍速/搜索、右侧互动栏、标题/作者、评论/进度、底部导航以及系统状态栏；进入后短暂提示“轻点屏幕或双指收拢退出”；轻点屏幕、双指收拢或系统返回都可退出。
  - 视频页手势只让 PageView 接管竖向滑动，双指捏合由独立 Listener 处理，避免缩放识别器和纵向翻页抢手势。
  - 长按视频时隐藏标题、互动按钮、进度条、源切换、pager 返回键和底部 tab 栏，松手恢复；锁定时再次长按下滑取消 2x 锁定。长按开始只给一次轻震动，松手/取消不震动。
  - 4 个 tab 用 IndexedStack 保状态：切换 tab 不重载 feed / 消息 / 我的；feed 切走时暂停。已经在首页时再点一次「首页」会清空当前流并重新拉推荐。
  - 预加载接下来 N 个视频（默认 4，可在「我的 → 设置 → 视频预加载」调 0–6）：当前视频开始加载约 180ms 后，后台初始化后续 N 条（不播放），PageView 的 cache extent 同步跟随设置；滑到下一条时直接播放，不再重新解析/初始化。OHOS AVPlayer 的 PlaybackStrategy 设置 `preferredBufferDuration: 10`，每条预加载只保留约 10 秒缓冲；滑走后的旧页面会释放控制器，避免 AVPlayer 数量堆积。日志可见 N 条 `[preload] ready active=false`，滑入时出现 `activate ... preloaded=true`。
  - 设置页新增「视频预加载」步进器，默认 4 条，可在 0–6 之间调整并持久化；修改后首页和作者视频流立即按新数量预加载。
  - 右侧头像下方有 dy 式关注胶囊：红色「关注」/灰色「已关注」，点了直接关注/取消；B站和抖音登录态都可用（抖音同时传 user_id + sec_user_id）。底部作者行不再重复放关注按钮。
- 首页右上角搜索：搜索按钮和倍速按钮并排，搜索按钮在最右；点击进入独立搜索页，返回后视频自动继续。
- 底部悬浮玻璃胶囊 tab：58 高、双侧留白、BackdropFilter 模糊 + 半透明渐变 + 高光边框；视频页和所有内容页统一深色烟色玻璃；长按视频或弹出键盘时自动隐藏，不用再占一块大白色底栏。
- 消息页拆为“私信 / 互动提醒”两个 tab，默认私信；互动提醒只在 tab 激活时拉取。B站私信默认显示全部会话（不再默认只看互关），会话打开自动滚到最新消息，B站/抖音登录卡都支持重新登录和退出登录。B站会话的用户名/头像会写入本地 `bili_dm_profiles_<uid>.json`，启动先用缓存显示，再批量请求 `account/v1/user/cards` 更新；避免 get_sessions 缺 account_info 时整页显示 UID。
- 全局暗色玻璃主题：`glass.dart` 提供 `buildArchipelagoTheme()`、`AppBackdrop`、`GlassScaffold`、`GlassPanel`；我的、消息、评论区、搜索、B站/抖音私聊、扫码登录、作者主页全部统一为深色渐变 + 低亮度蓝/紫/青光晕 + 模糊玻璃卡片/输入框。二维码本体保留白底以便扫码。
- 评论（内嵌在视频页底部，不再弹半屏 sheet）：
  - 点评论区时视频自动缩到上半屏并继续播放，评论面板停在下半屏；关闭后恢复全屏；系统返回键先收起评论。键盘弹出时面板按可视区布局，标题不压状态栏。竖屏视频打开评论时完整显示并用模糊背景补边。
  - B站/抖音一级评论、二级回复内联在一级评论下方展开，不再新开页面；主输入框可切换为「回复 @用户」，二级回复也支持内联回复。
  - B站评论/回复与抖音评论/回复已接 TicketGuard/dtrait；抖音点赞、关注、评论/回复写操作已用真机登录态验证（点赞和关注验证后已恢复，测试评论留在《流感》视频下）。抖音评论/私信/直播弹幕里的内置表情码会按 `assets/douyin_emoji/` 本地表情表渲染。
- 点赞/评论/分享数统一按 `k` / `m` / `b` 缩写显示（如 `13.1k`、`1.2m`）。
- 作者主页：
  - 点击 feed 头像进入个人主页；支持作者视频网格、作者视频全屏竖滑播放、B站关注/取消关注；
  - B站主页适配为 2 列横封面，抖音为 3 列竖封面；B站作者视频列表来自 `space/wbi/arc/search`；
  - 抖音主页/作品读取已通；抖音关注/取消关注已接入 web `commit/follow/user`，与 feed 关注胶囊共用登录态。
- 播放控制：
  - 右上角倍速菜单（0.5x / 0.75x / 1x / 1.25x / 1.5x / 2x）；
  - 长按视频临时 2x，松手恢复；长按并下滑锁定 2x（速度按钮显示锁图标）；
  - 已锁定时再次长按下滑取消锁定，恢复到锁定前的倍速；
  - 暂停时显示缩小后的中央播放标识（52px 圆、34px 图标），不再是大圆；倍速在一个 feed（含作者视频分页）内共享。
- B站 WBI 搜索（首页右上角进入，输入关键词返回结果；真机验证用 "hello"）。
- 直播 tab（B站 + 抖音统一内容）：
  - B站推荐直播间（`xlive/web-interface/v1/index/getListV2`）与抖音直播推荐流（`live.douyin.com/webcast/feed`，登录态）混合展示，来源角标区分；支持刷新和页内快捷筛选，初始筛选跟随「我的 → 设置」的视频来源。
  - 直播间播放选择 B站 HLS（优先 `http_hls`）和抖音 HLS；真机验证两端直播均可播放。
  - 竖屏直播间：直播画面顶部下移到屏幕高度约 1/5 处（顶栏贴顶并避让状态栏）；弹幕作为透明列表浮层悬浮在直播间下方，不设独立标题栏/分隔线，靠近直播间的顶部使用 ShaderMask + 渐变遮罩做渐隐；列表项为昵称 + 弹幕内容，昵称可点击进入 B站/抖音个人主页。点击全屏按钮进入横屏全屏后，聊天列表隐藏，弹幕改为视频内滚动显示；退出全屏恢复竖屏列表。B站用 `dM/gethistory` 轮询 + 抖音用 `webcast/im/fetch`（WBI/webcast 的 `a_bogus`、cursor 与 internal_ext 续拉）解析 WebcastChatMessage；抖音弹幕里的内置表情代码会按本地表情表解析。
  - 发送弹幕：B站 `msg/send`，抖音 `webcast/room/chat/`；抖音发送链路已实测，B站发送接口已接。
  - 为支持直播 HLS 的 Referer 头，项目本地 vendored 了 `video_player_ohos`（`apps/mobile/packages/video_player_ohos`），修补了带 headers 的 MediaSource 被 `avPlayer.url` 二次覆盖导致直播黑屏/报错的问题。
- B站 MP4 播放（`view` + `playurl?fnval=1`，`video_player_ohos`）。
- B站扫码登录页（二维码 + 轮询 + Cookie 持久化；已真机验证）。
- 抖音扫码登录页 + Cookie 持久化；登录后补访问 `/jingxuan` 与 live 页收集页面 Cookie（当前环境能拿到 `UIFID_TEMP`）。写接口返回 `status_code: 8` 表示服务端会话被顶/失效，应重新登录；官方帮助页的短信/刷脸验证是登录时按需弹出的，不是所有写操作的前置条件。
- B站私信：会话列表 / 历史消息 / 文本发送与表情解析；会话用户昵称/头像本地缓存，后台批量刷新；历史消息和聊天图片本地缓存、优先展示，再合并刷新结果；富消息仍可点开视频播放。
  - 富消息：视频/专栏/动态分享显示封面+标题+作者卡片（卡片宽 200，已收窄），视频卡片可点开 B站播放；图片消息直接显示；文本里的 `[doge]` 等表情按登录态表情面板（`x/emote/user/panel/web?business=reply`）映射成图片。群聊中每条 incoming 消息、以及直聊中的 incoming 分享卡上方显示发送者头像+昵称；自己的消息保持右侧。
- 抖音私信：REST + protobuf 读取会话列表与历史（`imapi.douyin.com`，会话名/头像批量补全）；会话名优先取 Desktop 好友列表 `/aweme/v1/web/familiar/list/` 的 `remark_name`（`im/user/info` 只补昵称/头像），没有备注才用昵称；群聊发送者名称同样优先备注；聊天历史按账号+会话缓存到本地，进会话先展示缓存再刷新合并新消息；聊天图片落盘缓存到 `chat_media/`；聊天页可浏览、可发送文本。抖音好友私信展示火花天数：从会话 core ext 的 `a:consecutive_chat` / `a:consecutive_chat_data` 解析天数与状态，会话列表和聊天页显示 🔥 天数（灰/待重燃有不同颜色）。发送走 PC-IM `v1/message/send`，补齐 identity_security token、TicketGuard、a_bogus、会话 ticket；真机发送测试文本成功，气泡立即在右侧显示。文本里的抖音内置表情代码会按本地表情表解析。
  - 富消息：分享视频（8）/图文（77）/链接（26）/用户（25）/作品卡片显示封面、标题、作者（卡片宽 200，已收窄）；`big emoji`/收藏表情包（5）和图片（27）直接显示；内置小表情按本地 141 个映射渲染，文字里的 `[微笑]` 等代码转成图片；消息页最后一条预览也带 `[视频] 标题`/`[图文] 标题`。群聊中每条 incoming 消息、以及直聊中的 incoming 分享卡上方显示发送者头像+昵称；自己的消息保持右侧。
  - 统一消息箱：B站会话和抖音会话合并成一条列表，按最后消息时间混排，默认全部；每行只带 B站/抖音来源角标。筛选菜单可切全部来源/B站/抖音，并保留 B站「互关/全部」范围。
  - 消息箱本地优先：会话列表和会话消息按 B站 uid 缓存到本地 JSON（会话区分互关/全部，单会话最多缓存 300 条消息）。
  - 打开消息箱先展示本地缓存，再后台刷新；刷新会话列表只更新内容不空白，聊天页刷新按 msg_key 合并新旧消息，保留之前消息和当前阅读位置，不会跳回顶部或清空列表。
- 登录 Cookie 持久化：重装后仍保持登录。
- 消息页顶部「互动提醒」：合并 B站/抖音的点赞、回复、关注提醒，默认最近 2 条；可按类型筛选并用计数查看规模，展开最多 20 条。B站用 `msgfeed/like`、`msgfeed/reply`、粉丝未读/粉丝列表；抖音用 `aweme/v1/web/notice` 的 notice_group=3/2/401；所有条目带来源角标、头像、动作、时间，点开消息页时加载，刷新时重新拉取。
- 视频观看统计（本机 `video_stats.json`）：
  - 每次离开当前视频（滑动切换、切 tab、退出、App 进入后台）记录一段停留时长，同时记录视频平台/ID/标题/作者、时长、横竖屏、分区/类型、标签、是否加载过 detail 元数据、观看次数与最近观看时间。
  - B站视频从 `video_play_json` 追加真实标签和分区（`tname`），抖音从 feed `text_extra` / 标题解析话题标签；按停留时长聚合常看标签、视频类型、平台和横竖屏。
  - 我的 → 设置 → 观看统计可查看累计停留、观看次数、视频数、Top 标签、Top 类型和最近观看。
  - 修复缓存页面收不到 active 更新：PageView 用 `ValueNotifier<int> activeIndex` 驱动每个 ReelView，滑走后旧视频会暂停并结算停留，滑入的目标视频正常接管。
- 我的 → 设置（新）：
  - 视频来源：综合 / 抖音 / B站，默认综合；设置后首页会重新加载，直播页也跟随该默认来源。
  - 默认画质：480p / 720p / 1080p，默认 720p；B站用 `playurl` 的 qn=32/64/80 并带登录 Cookie，抖音从 `video.bit_rate` 选对应 gear 并优先走 `/aweme/v1/play/` 解析；视频流会在画质变化后重新加载。
  - 两个偏好写入本地 `archipelago_settings.json`，重启保持；重装后默认仍为综合/720p。
- Rust core：`coreInfoJson()` / `ping()` 真机调用。

## 目录

- `apps/mobile/`：Flutter UI（含 `ohos/`、`android/`、`ios/`）
- `apps/mobile/rust/`：Rust core + Flutter-Rust bridge
  - `crates/archipelago-core/`：网络、Cookie、WBI、B站/抖音适配器和签名
  - `src/api/simple.rs`：FRB 暴露给 Dart 的 API
- `scripts/build_ohos.sh`：ASCII staging + 自动签名构建
- `docs/`：spike 记录、协议笔记
- `artifacts/`：构建出的 HAP / Android APK；Android 截图在 `artifacts/android-20261224/`

## 构建（Android）

Android 端用官方 Flutter 3.50.4（OHOS 分支没有对应 revision 的 Android 引擎产物）。需要 Android SDK 36、NDK 28.2.13676358、JDK 17，以及 Rust 的 `aarch64-linux-android` 等 target。

```bash
# release APK，默认构建 arm64-v8a
./scripts/build_android.sh

# debug APK
BUILD_MODE=debug ./scripts/build_android.sh

# 构建 + adb 安装 + 启动
INSTALL=1 ./scripts/build_android.sh
```

产物：`artifacts/tomuch-android-release.apk` / `artifacts/tomuch-android-debug.apk`。

Android 工具链路径默认为官方 Flutter `/tmp/flutter-android/flutter`、SDK `$HOME/Library/Android/sdk`；可用 `ANDROID_FLUTTER_SDK` / `ANDROID_HOME` 覆盖。Release 当前使用 debug 签名，正式分发前需换 release keystore。详见 [docs/android-port.md](<docs/android-port.md>)。

## 构建（HarmonyOS）

Hvigor 不接受中文路径，所以构建脚本会把工程 rsync 到 `/tmp/archipelago-mobile`，工具链放在 `/private/tmp/archipelago-toolchains`。

```bash
./scripts/build_ohos.sh                 # debug HAP
BUILD_MODE=release ./scripts/build_ohos.sh   # 日常使用推荐
BUILD_MODE=profile ./scripts/build_ohos.sh
# 构建 + 安装 + 启动
INSTALL=1 ./scripts/build_ohos.sh
```

产物：`artifacts/tomuch-debug.hap`（debug）、`artifacts/tomuch-release.hap`（release，约 45MB，日常使用推荐）、`artifacts/tomuch-profile.hap`（profile）。

首次构建会触发 AGC 自动签名（需要 Huawei 账号登录）；签名材料在 `/private/tmp/archipelago-toolchains/home/.ohos/config`，不要提交。

## 工具链

- Flutter-OH：`/private/tmp/archipelago-toolchains/flutter-ohos`（3.47.7-ohos-1.0.1）
- 官方 Flutter（Android）：`/tmp/flutter-android/flutter`（3.50.4）
- Android SDK：`$HOME/Library/Android/sdk`（platform 36、build-tools 36.0.0、NDK 28.2.13676358、CMake 3.22.1）
- Rust：`/private/tmp/archipelago-toolchains/cargo` / `rustup`
- DevEco Studio：`/Applications/DevEco-Studio.app/Contents/sdk`
- 设备：`devecocli device list` 可见 HUAWEI Mate XTs（API 26）

环境变量示例：

```bash
export HOME="/private/tmp/archipelago-toolchains/home"
export PUB_CACHE="/private/tmp/archipelago-toolchains/pub-cache"
export DEVECO_SDK_HOME="/Applications/DevEco-Studio.app/Contents/sdk"
export OHOS_SDK_HOME="/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/native"
export RUSTUP_HOME="/private/tmp/archipelago-toolchains/rustup"
export CARGO_HOME="/private/tmp/archipelago-toolchains/cargo"
export PATH="/private/tmp/archipelago-toolchains/cargo/bin:/private/tmp/archipelago-toolchains/flutter-ohos/bin:/Applications/DevEco-Studio.app/Contents/tools/ohpm/bin:/Applications/DevEco-Studio.app/Contents/tools/hvigor/bin:/Applications/DevEco-Studio.app/Contents/tools/node/bin:$PATH"
```

## 下一步

1. Android 端补二维码登录回归、写操作回归、release 签名，并决定最终 ABI/最低系统版本策略；详见 `docs/android-port.md`。
2. 抖音写操作验证：点赞（新登录态）、发评论、关注、私信发送；若继续返回 `status_code: 8` 或二次验证，接入 acrawler/challenge template 或 WebView 原生签名。
3. 抖音搜索、私信 WSS 实时刷新 + 本地缓存；B站私信真实收件人发送验证。
4. 合并搜索、聚合会话、本地 SQLite。
5. 性能/内存 profiling。

## 注意

- 这是非官方客户端，接口/签名可能随时变化；只操作自己的账号和已授权数据。
- 抖音扫码后的 `/jingxuan` 在部分环境下返回 acrawler 验证中间页，当前只稳定拿到 `UIFID_TEMP`，未拿到完整 `UIFID`/`web_sign_token`；私信读取已验证，写接口若继续被风控，下一步需补 acrawler/challenge template 或 WebView 签名。
- 只做安装包分发；iOS 后续需要签名/描述文件，鸿蒙给别人装需要 release 签名/企业 In-house 资格。
