import os
from collections import Counter
from math import ceil
from pathlib import Path

from openpyxl import Workbook
from openpyxl.formatting.rule import FormulaRule
from openpyxl.styles import Alignment, Border, Font, PatternFill, Side
from openpyxl.worksheet.datavalidation import DataValidation

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "docs" / "requirements" / "需求-Bug-体验问题总表.xlsx"

HEADERS = [
    "编号",
    "类型",
    "需求名称/Bug名称/体验问题名称",
    "需求描述/体验描述/Bug描述",
    "修复/实现的价值",
    "是否获取zhengyang同意",
    "是否已经修复/实现完成",
    "来源/备注",
]

WIDTHS = [23, 11, 34, 66, 44, 17, 17, 50]

MAIN_ROWS = [
    # 需求
    [
        "REQ-2026-12-24-01",
        "需求",
        "斗鱼登录与直播接入",
        "接入斗鱼扫码登录、斗鱼直播列表/房间详情/播放与来源标识；直播 Tab 和搜索可进入斗鱼直播间。账号密码/手机号入口按平台风控置灰；斗鱼弹幕、完整人物主页、VOD 播放未接入。",
        "补齐斗鱼来源，三端直播可在 ToMuch 内直接观看，来源可识别，减少跳端。",
        "是",
        "部分",
        "2026-12-24 实施记录；斗鱼扫码最终完成未复验；斗鱼 VOD/弹幕未接",
    ],
    [
        "REQ-2026-12-24-02",
        "需求",
        "抖音、B站、斗鱼三端聚合搜索",
        "搜索页同时请求 B站 WBI 视频/人物/直播、抖音 general/user/live、斗鱼 show/user/video；统一结果模型与字段适配，人物置顶，三端分平台展示 loading/失败/重试，每平台最多 4 条并按相关度/发布时间排序。",
        "一个搜索入口查三端，降低平台切换成本，统一字段和失败降级。",
        "是",
        "是",
        "抖音搜索需登录；斗鱼搜索受限流时回退直播列表，视频结果可能失败",
    ],
    [
        "REQ-2026-12-24-03",
        "需求",
        "首页视频预缓存与启动即播",
        "新增 FeedCache，按来源保存最多“预加载数量”条已适配 feed 队列（30 分钟有效）；启动先恢复缓存并直接起播缓存项，同时后台追加新结果且不中断播放；损坏/过期缓存自动删除。",
        "缩短首页冷启动等待，优先播放已缓存内容，减少白屏/等待。",
        "是",
        "部分",
        "10s 视频字节级缓存未实现；冷启动未默认启用预加载数据，见 BUG-010",
    ],
    [
        "REQ-2026-12-24-04",
        "需求",
        "播放器长按分区与设置菜单",
        "长按按位置分区：左右各 20% 边缘 2x 加速，中间 60% 打开播放设置；0.5 秒触发并震动；设置含预加载数量、画质、倍速、自动下一个、清屏入口，持久化。",
        "降低误触、集中播放控制，提升单手操作和个性化设置效率。",
        "是",
        "部分",
        "画质对当前视频即时重载未实现（下一批/下一次解析生效）",
    ],
    [
        "REQ-2026-12-24-05",
        "需求",
        "直播 Tab 增加「我的关注」",
        "直播 Tab 顶部“我的关注”接入 B站 GetWebList、抖音 follow_top、斗鱼 follow/list；仅展示正在直播的关注主播，按开播时间/人气排序、去重、标注来源；支持 60 秒自动刷新、手动刷新及空/失败态。",
        "优先看到关注主播开播，提高直播 Tab 相关性和回访效率。",
        "是",
        "是",
        "需对应平台登录态；覆盖 B站/抖音/斗鱼",
    ],
    [
        "REQ-2026-12-24-06",
        "需求",
        "搜索结果人物优先与直播入口",
        "人物搜索覆盖三端；人物卡展示头像、昵称、来源、粉丝数和直播中角标；精确/前缀/包含匹配排序，直播优先；点击直播人物直接进直播间，未开播进 B站/抖音主页，斗鱼提供资料页；直播失败提供重试。",
        "缩短从搜索到直播间/人物主页的路径，提升主播发现和直播引流。",
        "是",
        "是",
        "抖音需登录；斗鱼仅提供资料页",
    ],
    [
        "REQ-2026-12-24-07",
        "需求",
        "多方式登录（账号密码 / 手机号）",
        "B站/抖音/斗鱼登录页统一登录方式框架，保留扫码登录；账号密码/手机号入口因平台 Geetest/滑块/短信风控暂无安全验证组件而置灰说明；重新登录前增加确认。",
        "统一登录体验与切换确认，保留扫码可用，为后续多方式登录预留入口；实际账号密码/手机号登录未实现。",
        "是",
        "部分",
        "仅扫码登录可用；平台风控验证未接入",
    ],
    [
        "REQ-2026-12-24-08",
        "需求",
        "视频流内 B站/抖音视频出现比例控制器",
        "在首页综合视频流增加 B站/抖音视频出现比例控制器：用户可设置两端内容在流中的目标比例（如 B站 40% / 抖音 60%，支持滑块或预设），综合流按比例混排；刷新、分页、预加载和缓存队列均遵守该比例；单端内容不足时自动由另一端补足并提示。本期覆盖 B站/抖音，斗鱼后续进入视频流时再纳入。",
        "让用户主动控制信息流的内容构成，避免单一平台刷屏，在个性化与内容多样性之间取得平衡。",
        "是",
        "否",
        "2026-12-24 zhengyang 直接需求；默认比例、控制形式、生效时机待实现前确认",
    ],
    [
        "REQ-2026-12-24-09",
        "需求",
        "陌生模式按钮（无个性化推荐 / 游客推荐）",
        "新增“陌生模式”按钮：开启后首页 B站/抖音视频流改为以未登录/访客身份请求推荐，推流不再受当前账号观看习惯影响；登录态仍然保留，查看评论、发送评论、点赞、关注等互动继续使用账号身份。关闭后恢复账号个性化推荐；后续接入视频流的平台沿用同一模式。",
        "让用户在不退出登录、不影响评论互动的前提下关闭平台基于观看习惯的个性化推流，获得更中性的内容流，提升推荐自主权。",
        "是",
        "否",
        "2026-12-24 zhengyang 直接需求；按钮命名/入口位置/默认状态/匿名请求可用性待实现前确认",
    ],
    [
        "REQ-2026-12-24-10",
        "需求",
        "私聊消息类型完善与不支持提示",
        "完善 B站/抖音（及后续平台）私聊消息渲染：除现有文字、视频分享、表情外，补齐图片、表情包/大表情、语音、直播分享、图文/作品/用户/链接/动态/专栏等分享卡片、系统提示/撤回等平台常见消息类型；小程序相关消息不做适配。平台未提供或暂无法解析的未知类型统一展示“该消息暂不支持”占位，不出现空白、原始 JSON 或错误块；会话列表预览同步使用兜底文案。",
        "解决私聊大量消息无法正常查看的问题，提升多平台私信可读性和完整性；未知类型明确降级，避免用户误以为消息丢失。",
        "是",
        "否",
        "2026-12-24 zhengyang 直接需求；具体覆盖清单按 B站/抖音协议逐类确认，小程序类消息明确排除",
    ],
    [
        "REQ-2026-12-24-11",
        "需求",
        "聚合相机扫码授权其他设备登录",
        "将 B站、抖音、斗鱼等平台的“调用相机扫描二维码、授权其他设备登录”能力聚合为一个统一扫码入口：用户用本机相机扫描 TV/PC/平板等其他设备上显示的登录二维码，识别所属平台与二维码类型后，调用对应平台的扫码确认/授权流程，完成其他设备登录；不是集中展示各平台登录二维码，也不是用本机生成二维码。需处理相机权限、二维码识别、平台识别、登录确认/取消、二维码过期和未知码提示。",
        "一个入口完成多平台跨设备扫码授权，减少在多个平台 App 间切换，方便 TV/PC 等设备登录。",
        "是",
        "否",
        "2026-12-24 zhengyang 直接需求并澄清：聚合的是调用相机扫描、授权其他设备登录，不是二维码集中展示；难度较高，保持低优先级/后续迭代；平台覆盖与二维码协议待评估",
    ],
    # Bug
    [
        "BUG-001",
        "Bug",
        "B站互动提醒旧数据重启后可能丢失",
        "B站互动提醒旧数据仅内存合并、未持久化，重启可能丢失；已写入 interaction_notices.json（最多 200 条），启动先读缓存再网络合并，登出按平台清理。",
        "避免重启丢失互动提醒，保障提醒计数与历史完整性。",
        "是",
        "是",
        "2026-12-24 复核；Android 缓存文件约 47KB",
    ],
    [
        "BUG-002",
        "Bug",
        "直播页筛选与设置“视频来源”双轨",
        "直播页页内筛选与设置“视频来源”双轨，设置变化会覆盖手动筛选；已增加“跟随设置”模式，手动选择后不被设置覆盖。",
        "筛选行为可预期，避免用户选择被重置。",
        "是",
        "是",
        "2026-12-24 复核",
    ],
    [
        "BUG-003",
        "Bug",
        "B站推荐首帧被 tags 串行请求拖慢",
        "B站推荐 video_play_json 内串行请求 tags 拖慢首帧；已拆为异步 bilibili_tags_json，播放请求不再等待 tags。",
        "降低 B站首帧延迟，提升首页起播速度。",
        "是",
        "是",
        "2026-12-24 复核",
    ],
    [
        "BUG-004",
        "Bug",
        "B站私信未读 ack 未接，抖音会话未读写死 0",
        "B站私信未读 ack 未接、抖音未读写死 0；B站 update_ack 已实测，抖音解析真实 badge_count 并调用 mark_read，但平台列表 badge 未在验证窗口回写。",
        "未读状态真实展示，已读回执/跨端同步更准确。",
        "是",
        "部分",
        "B站 ack 已实测；抖音 mark_read 平台回写待复核",
    ],
    [
        "BUG-005",
        "Bug",
        "抖音视频评论偶发只返回 1 条",
        "抖音某视频评论计数 2.2k 但仅显示 1 条，偶发；已提升到 50 条并增加部分可见评论提示、重新加载按钮；原视频仍未能稳定复现。",
        "避免评论内容缺失导致误判，提供重试兜底。",
        "待确认",
        "否",
        "待复现；2026-12-24 已补重试与部分结果显示",
    ],
    [
        "BUG-006",
        "Bug",
        "切页时出现大量 native image buffer 错误日志",
        "切页时 OHOS 纹理释放产生大量 OH_NativeImage_AcquireNativeWindowBuffer ret=40601000 日志；已调整 release/注销纹理时序并延迟回收，12 次压测仍有 632 次日志，无黑屏。",
        "降低播放器资源释放风险，保障长时间滑动稳定性。",
        "待确认",
        "否",
        "待观察；压测仍有日志，无可见黑屏",
    ],
    [
        "BUG-007",
        "Bug",
        "观看统计停留时长与“观看次数”口径不一致",
        "观看统计停留包含暂停/后台时间，观看次数实际是分段次数，视频类型含平台兜底；已改为仅统计前台播放时长、播放段数，并统一平台分类口径。",
        "统计指标真实可解释，避免误导用户。",
        "是",
        "是",
        "2026-12-24 复核",
    ],
    [
        "BUG-008",
        "Bug",
        "B站私信仅加载最近 50 条",
        "B站私信仅加载最近 50 条，无更早入口；已通过 end_seqno 加载更早消息，加入日期分隔和滚动位置保持。",
        "长会话可回看历史消息，减少跳 B站客户端。",
        "是",
        "是",
        "2026-12-24 复核；证据 08-bili-chat-history-date.png",
    ],
    [
        "BUG-009",
        "Bug",
        "竖屏评论打开后视频上移，标题/点赞等组件未隐藏",
        "竖屏视频点开评论区后视频上移，标题、点赞/评论/分享等右侧互动组件仍显示并覆盖在视频上，影响观看；预期评论区打开时隐藏这些组件，关闭后恢复。",
        "保证评论浏览时视频主体无遮挡，提升观看清晰度和评论操作体验。",
        "是",
        "否",
        "2026-12-24 zhengyang 直接反馈；待修复",
    ],
    [
        "BUG-010",
        "Bug",
        "冷启动到首页仍需加载，未默认启用预加载数据",
        "冷启动进入首页时仍需加载一段时间，没有默认启用上一次预加载/缓存的数据；预期存在有效缓存时直接播放缓存视频，再后台刷新，不应先出现加载等待。",
        "让预加载数据真正转化为启动即播，消除冷启动等待，提升首屏体验与留存。",
        "是",
        "否",
        "2026-12-24 zhengyang 直接反馈；与 REQ-03 相关，需排查 FeedCache 恢复、缓存有效性与首帧起播时序",
    ],
    # 体验问题
    [
        "UX-001",
        "体验问题",
        "清屏模式入口只有双指捏合",
        "清屏模式只能双指捏合进入，入口难发现；已在播放器设置入口/中间长按播放设置中增加“进入清屏模式”。",
        "提升功能可发现性，降低学习成本。",
        "是",
        "是",
        "2026-12-24 复核",
    ],
    [
        "UX-002",
        "体验问题",
        "多个高频触控区域偏小",
        "关注胶囊、搜索、播放设置、评论回复/查看回复、倍速按钮触控区域偏小；已按 44×44 命中区处理，视觉尺寸基本保持。",
        "减少点不中/误触，提高高频操作效率。",
        "是",
        "是",
        "2026-12-24 复核",
    ],
    [
        "UX-003",
        "体验问题",
        "评论点赞与分享交互不完整",
        "评论点赞静态、分享仅复制链接；按降级方案：分享改为明确“复制链接”文案与链接图标，评论点赞数改为静态文字“赞 N”，未接点赞写接口。",
        "消除“看起来可点但无反馈”的假控件，明确分享路径。",
        "是",
        "是",
        "降级方案，非完整实现；未接评论点赞写接口",
    ],
    [
        "UX-004",
        "体验问题",
        "B站私信长会话缺少日期分隔与更早消息入口",
        "B站私信长会话缺日期分隔/更早消息入口；已加日期分隔和“加载更早的消息”，分页并保持阅读位置。",
        "提升长会话可读性和历史回看效率。",
        "是",
        "是",
        "与 BUG-008 同一实现；2026-12-24 复核",
    ],
    [
        "UX-005",
        "体验问题",
        "观看统计的部分指标命名与含义不一致",
        "观看统计“观看次数”实际是分段次数，“视频类型”含平台兜底；已改为“前台播放时长 / 播放段数”，剔除平台兜底并新增“来源平台”维度。",
        "指标命名与含义一致，降低理解成本。",
        "是",
        "是",
        "与 BUG-007 同一实现；2026-12-24 复核",
    ],
    [
        "UX-006",
        "体验问题",
        "首轮审查若干 P2 体验项仍待复核",
        "首轮审查 8 项 P2 体验问题（11px 文字/低对比、假拖拽把手、回复反馈弱、加载重复、错误死胡同、B站提醒头像、设置信息架构、播放失败无重试）待复核；2026-12-24 已完成复核并逐项处理。",
        "整体可读性、反馈、错误恢复和信息架构提升。",
        "是",
        "是",
        "已完成复核；加载重复项按已复核关闭，详见 UX 文档",
    ],
    [
        "UX-007",
        "体验问题",
        "「我的关注」直播按平台集中排列，未交叉混排",
        "直播 Tab「我的关注」当前会一次性列完单平台内容；期望按平台交叉混排，以抖音、B站交替为基线（如 抖音→B站→抖音→B站……），后续接入其他平台也按统一交叉规则参与混排，不再按平台分组连续展示。",
        "避免单平台连续霸屏，提升多平台关注主播的曝光均衡和浏览多样性；后续扩展平台时保持一致的混排规则。",
        "是",
        "否",
        "2026-12-24 zhengyang 直接反馈；起始平台、交叉规则及后续多平台权重待实现前确认",
    ],
    [
        "UX-008",
        "体验问题",
        "抖音式预加载/冷启动无感体验待挖掘",
        "抖音的预加载与冷启动播放几乎无感，ToMuch 冷启动到首页仍需加载；需要挖掘抖音网页端/播放器的预加载队列、首帧解码、首条自动播放和缓存复用逻辑，找出可借鉴的实现，缩小冷启动首播差距。",
        "明确抖音无感冷启动的技术原因，为 ToMuch 从“只持久化队列”升级到“首帧/媒体缓存+提前初始化解码”提供依据，提升启动即播体验。",
        "是",
        "否",
        "2026-12-24 zhengyang 反馈；公开线索：BaseVideo.vue 用 preload + currentTime=0 强制首帧 + 首条 autoplay；PR #98 指出仅下载字节仍显示 poster、需 seek 触发起帧；Turbo-Browser #1001 显示网页版并非所有环境都无感。ToMuch FeedCache 仅持久化元数据，不持久化视频字节。",
    ],
    [
        "UX-009",
        "体验问题",
        "视频持久化缓存总量不得超过 200MB，超限自动清理",
        "视频持久化缓存（预加载队列对应的视频首帧、媒体片段及缓存文件）总占用不得超过 200MB；在写入缓存、启动恢复或后台刷新时检查容量，超过上限时自动清理旧缓存/最久未使用条目，优先保留当前播放与最近预加载内容；清理过程不得影响正在播放或造成缓存损坏。",
        "防止持久化缓存无限增长占用存储、拖慢 I/O 或影响设备体验；在保留启动即播能力的同时让缓存占用可控。",
        "是",
        "否",
        "2026-12-24 zhengyang 直接反馈；与 REQ-03/BUG-010/UX-008 相关；200MB 为总上限，清理策略（LRU/按时间/按剩余空间）、保留当前播放项、是否展示占用待实现前确认",
    ],
    [
        "UX-010",
        "体验问题",
        "视频页设置类按钮过多，入口分散",
        "视频页现有过多设置类按钮/入口（倍速、来源比例、播放设置等），占用观看区域且分散；应将这些设置类入口统一收敛到“长按中间区域弹出的播放设置”和“我的-设置”中，视频页只保留必要的观看与内容操作（如搜索、点赞、评论、分享等）。",
        "减少视频页按钮堆叠和视觉干扰，提升沉浸感与可用观看面积；设置入口集中，降低误触和认知负担。",
        "是",
        "否",
        "2026-12-24 zhengyang 直接反馈；需确认保留哪些非设置类按钮（如搜索）及长按弹窗与“我的-设置”的分工",
    ],
]

HISTORY_ROWS = [
    [
        "H-001", "Bug", "表情资源未打包",
        "抖音聊天、直播弹幕和评论使用的内置表情资源未打进包，出现红色 Unable to load asset 方块；已将 assets/douyin_emoji 打包并补齐评论表情解析。",
        "聊天/弹幕/评论表情正常显示，消除错误占位。",
        "是", "是", "2026-12-23 审查·本轮已修第 1 条",
    ],
    [
        "H-002", "Bug", "首页上下滑切视频不稳定",
        "全屏 ScaleGestureRecognizer 参与手势竞争，自动化上滑约 1/3 成功；已改为 Listener 只跟踪双指捏合，PageView 竖向滑动恢复。",
        "保证首页连续上下滑切视频稳定，恢复核心浏览手势。",
        "是", "是", "2026-12-23 审查·本轮已修第 2 条",
    ],
    [
        "H-003", "Bug", "系统返回键未关闭评论/清屏",
        "系统返回键直接退应用或作者页，未先收起内联评论/退出清屏；已为 FeedPage、ReelPagerPage 增加 PopScope 分层返回。",
        "返回行为符合页面层级，避免误退。",
        "是", "是", "2026-12-23 审查·本轮已修第 3 条",
    ],
    [
        "H-004", "Bug", "评论面板键盘弹出/竖屏视频裁切",
        "键盘弹出时评论面板标题被顶到状态栏，竖屏视频打开评论后被严重裁切；已按可视区布局、竖屏完整显示+模糊背景、空输入禁用发送。",
        "评论输入可用，视频和标题保持完整可见。",
        "是", "是", "2026-12-23 审查·本轮已修第 4 条",
    ],
    [
        "H-005", "体验问题", "互动提醒挤占私信首屏",
        "消息首屏优先展示互动提醒，挤占私信；已拆为“私信/互动提醒”两个 tab，默认私信，提醒只在对应 tab 激活时拉取。",
        "降低信息干扰，私信优先，减少无效请求。",
        "是", "是", "2026-12-23 审查·本轮已修第 5 条",
    ],
    [
        "H-006", "Bug", "B站私信默认仅互关但界面写全部",
        "B站私信默认筛选为互关，界面却显示“全部”；已改为默认全部会话，保留互关/全部筛选。",
        "筛选语义一致，会话可见性符合预期。",
        "是", "是", "2026-12-23 审查·本轮已修第 6 条",
    ],
    [
        "H-007", "Bug", "B站登录卡不刷新/无法退出",
        "B站扫码登录返回后卡片不刷新，且没有退出登录；已改为 Stateful 自动刷新并补齐退出登录，按钮层级与抖音一致。",
        "登录状态正确同步，支持重新登录/退出/切换账号。",
        "是", "是", "2026-12-23 审查·本轮已修第 7 条",
    ],
    [
        "H-008", "Bug", "Feed 状态/统计/预加载/改画质联动",
        "Feed activeIndex 只写不读、作者页/搜索页覆盖时统计继续计时、预加载在途切页不释放、改画质重置 feed；已分别用 activeIndex 驱动、暂停/恢复计时、释放 controller、新画质只影响新加载视频。",
        "播放状态、统计和预加载一致，避免状态错乱/重复请求。",
        "是", "是", "2026-12-23 审查·本轮已修第 8 条",
    ],
    [
        "H-009", "Bug", "抖音登录态被匿名 Cookie 覆盖",
        "抖音 feed/作者页在已登录时仍用匿名 Cookie，导致点赞/关注状态被覆盖；已改为已登录优先使用登录 Cookie，匿名仅作未登录兜底。",
        "登录态和互动状态准确，避免误判未关注/未点赞。",
        "是", "是", "2026-12-23 审查·本轮已修第 9 条",
    ],
    [
        "H-010", "体验问题", "聊天标题被挤/来源角标缺失",
        "聊天页标题被火花和刷新按钮挤压，头部没有平台来源角标；已改为标题优先、火花移到副标题、补来源徽标。",
        "聊天头部层级清晰，来源可识别。",
        "是", "是", "2026-12-23 审查·本轮已修第 10 条",
    ],
    [
        "H-011", "Bug", "B站私信打开停在最旧消息",
        "B站会话打开后停在最旧一条，需手动滚到底；已改为会话打开自动滚动到最新消息。",
        "打开会话即看到最新消息，符合聊天预期。",
        "是", "是", "2026-12-23 审查·本轮已修第 10 条",
    ],
    [
        "H-012", "Bug", "聊天发送后 controller 生命周期",
        "聊天发送/返回时使用已销毁的 controller/state；已修复 controller 生命周期与 mounted 守卫。",
        "避免异步返回后崩溃/异常，提升聊天稳定性。",
        "是", "是", "2026-12-23 审查·本轮已修第 10 条",
    ],
    [
        "H-013", "体验问题", "分享与提醒假控件/空评论可发送",
        "分享按钮、提醒条目看起来可点但无反馈，空评论仍可点击发送；已改为分享/提醒复制目标链接、空输入禁用发送。",
        "消除假控件，减少无效操作和误触。",
        "是", "是", "2026-12-23 审查·本轮已修第 11 条",
    ],
    [
        "H-014", "Bug", "评论发送/关注异步返回 mounted 守卫",
        "评论发送、关注等异步操作返回时 state 已销毁；已加 mounted 守卫。",
        "避免页面销毁后的 setState 异常/崩溃。",
        "是", "是", "2026-12-23 审查·本轮已修第 11 条",
    ],
    [
        "H-015", "体验问题", "设置双选中/统计入口信息层级",
        "来源/画质选项同时出现 radio+check 双选中；设置入口/统计副标题过长；已改为单选中并压缩副标题、统一最近观看相对时间。",
        "设置状态清晰，页面信息密度更合理。",
        "是", "是", "2026-12-23 审查·本轮已修第 12 条",
    ],
    [
        "H-016", "Bug", "直播全部页 hasMore 只看 B站",
        "直播“全部”分页是否还有更多只看 B站 hasMore，抖音有数据也被截断；已改为 B站 OR 抖音。",
        "双端直播分页完整，避免内容被提前截断。",
        "是", "是", "2026-12-23 审查·本轮已修第 12 条",
    ],
    [
        "H-017", "体验问题", "B站直播顶部文字对比度不足",
        "直播间顶部标题/主播/观看人数直接压在明亮视频上，对比度不足；已加顶部渐变遮罩和文字阴影。",
        "直播信息在明亮画面下仍可读。",
        "是", "是", "2026-12-24 直播补测修复",
    ],
    [
        "H-018", "体验问题", "B站私信大量显示 UID",
        "B站 get_sessions 缺 account_info 时列表大面积显示 UID；已新增批量用户名片接口、本地昵称/头像缓存和回填。",
        "会话列表可读性提升，弱网/接口缺失时仍有缓存兜底。",
        "是", "是", "2026-12-24 B站私信昵称缓存修复",
    ],
    [
        "H-019", "Bug", "抖音会话备注名不生效",
        "抖音 im/user/info 不返回 remark_name，导致备注名不生效；已改从桌面好友名册读取 remark_name 并按 uid/sec_uid 覆盖。",
        "会话名与好友备注一致，降低识别成本。",
        "是", "是", "2026-12-24 抖音备注来源修正",
    ],
    [
        "H-020", "Bug", "抖音空文本消息预览显示 {}",
        "抖音空文本消息在会话列表预览显示 {}；已改为 [文本] 兜底。",
        "消息预览可读，不暴露原始结构。",
        "是", "是", "2026-12-24 抖音聊天缓存修复",
    ],
    [
        "H-021", "Bug", "直播 HLS 带 Referer 播放黑屏",
        "带 Referer 头的 HLS MediaSource 被 video_player_ohos 二次覆盖，导致直播黑屏/报错；已本地修补播放器。",
        "B站/抖音直播 HLS 带鉴权头可正常播放。",
        "是", "是", "2026-12-23 直播 HLS 播放修复",
    ],
]

HEADER_FILL = PatternFill("solid", fgColor="1F4E79")
HEADER_FONT = Font(name="Microsoft YaHei", size=11, bold=True, color="FFFFFF")
BODY_FONT = Font(name="Microsoft YaHei", size=10, color="1F1F1F")
NOTE_FONT = Font(name="Microsoft YaHei", size=10, color="404040")
THIN = Side(style="thin", color="D0D7E5")
BORDER = Border(left=THIN, right=THIN, top=THIN, bottom=THIN)
ALT_FILL = PatternFill("solid", fgColor="F3F7FB")
CENTER = Alignment(horizontal="center", vertical="center", wrap_text=True)
LEFT = Alignment(horizontal="left", vertical="top", wrap_text=True)


def visual_len(value: object) -> int:
    return sum(2 if ord(ch) > 127 else 1 for ch in str(value))


def estimate_height(values, widths) -> float:
    lines = 1
    for value, width in zip(values, widths):
        if value is None:
            continue
        max_units = max(8, int(width - 2))
        for part in str(value).split("\n"):
            lines = max(lines, ceil(visual_len(part) / max_units))
    return min(190, max(30, lines * 15 + 10))


def style_table(sheet, rows):
    for col_idx, header in enumerate(HEADERS, start=1):
        cell = sheet.cell(row=1, column=col_idx, value=header)
        cell.fill = HEADER_FILL
        cell.font = HEADER_FONT
        cell.alignment = CENTER
        cell.border = BORDER
        sheet.column_dimensions[chr(64 + col_idx)].width = WIDTHS[col_idx - 1]
    sheet.row_dimensions[1].height = 40
    sheet.freeze_panes = "A2"
    sheet.sheet_view.showGridLines = False
    sheet.sheet_view.zoomScale = 90
    sheet.print_title_rows = "1:1"
    sheet.page_setup.orientation = "landscape"
    sheet.page_setup.fitToWidth = 1
    sheet.sheet_properties.pageSetUpPr.fitToPage = True

    for row_idx, row in enumerate(rows, start=2):
        for col_idx, value in enumerate(row, start=1):
            cell = sheet.cell(row=row_idx, column=col_idx, value=value)
            cell.font = BODY_FONT
            cell.border = BORDER
            cell.alignment = CENTER if col_idx in (1, 2, 6, 7) else LEFT
            if row_idx % 2 == 1:
                cell.fill = ALT_FILL
        sheet.row_dimensions[row_idx].height = estimate_height(row, WIDTHS)

    last_row = len(rows) + 1
    sheet.auto_filter.ref = f"A1:H{last_row}"

    dv_agree = DataValidation(
        type="list",
        formula1='"是,否,待确认"',
        allow_blank=False,
        showErrorMessage=True,
        errorTitle="取值不合法",
        error="请选择：是 / 否 / 待确认",
    )
    dv_done = DataValidation(
        type="list",
        formula1='"是,否,部分"',
        allow_blank=False,
        showErrorMessage=True,
        errorTitle="取值不合法",
        error="请选择：是 / 否 / 部分",
    )
    sheet.add_data_validation(dv_agree)
    sheet.add_data_validation(dv_done)
    dv_agree.add(f"F2:F{last_row}")
    dv_done.add(f"G2:G{last_row}")

    green = PatternFill("solid", fgColor="C6EFCE")
    yellow = PatternFill("solid", fgColor="FFEB9C")
    red = PatternFill("solid", fgColor="FFC7CE")
    green_font = Font(name="Microsoft YaHei", size=10, color="006100", bold=True)
    yellow_font = Font(name="Microsoft YaHei", size=10, color="9C6500", bold=True)
    red_font = Font(name="Microsoft YaHei", size=10, color="9C0006", bold=True)

    for col in ("F", "G"):
        rng = f"{col}2:{col}{last_row}"
        sheet.conditional_formatting.add(rng, FormulaRule(formula=[f'${col}2="是"'], fill=green, font=green_font, stopIfTrue=True))
        sheet.conditional_formatting.add(rng, FormulaRule(formula=[f'${col}2="部分"'], fill=yellow, font=yellow_font, stopIfTrue=True))
        sheet.conditional_formatting.add(rng, FormulaRule(formula=[f'${col}2="待确认"'], fill=yellow, font=yellow_font, stopIfTrue=True))
        sheet.conditional_formatting.add(rng, FormulaRule(formula=[f'${col}2="否"'], fill=red, font=red_font, stopIfTrue=True))


def style_note_sheet(sheet):
    sheet.sheet_view.showGridLines = False
    sheet.sheet_view.zoomScale = 95
    sheet.column_dimensions["A"].width = 28
    sheet.column_dimensions["B"].width = 92

    title = sheet.cell(row=1, column=1, value="ToMuch 需求 / Bug / 体验问题分表说明")
    title.font = Font(name="Microsoft YaHei", size=16, bold=True, color="1F4E79")
    sheet.merge_cells("A1:B1")
    sheet.row_dimensions[1].height = 30

    meta = [
        ("更新日期", "2026-12-24"),
        ("分表范围", "按类型分为「需求」「Bug」「体验问题」三个 sheet，当前共 31 项：需求 11 / Bug 10 / 体验问题 10"),
        ("历史已修复", "2026-12-23 审查及后续修复记录中已闭环的 21 项已并入对应分表，编号 H-xxx"),
        ("审批口径", "已完成/已实现项及 zhengyang 直接反馈项按已确认处理；其余未完成项标记“待确认”"),
        ("完成口径", "“是”=已修复/已实现；“部分”=有明确限制或仍有子项；“否”=未修复/未实现"),
    ]
    row = 3
    for key, value in meta:
        sheet.cell(row=row, column=1, value=key).font = Font(name="Microsoft YaHei", size=10, bold=True, color="1F4E79")
        sheet.cell(row=row, column=2, value=value).font = NOTE_FONT
        sheet.cell(row=row, column=2).alignment = LEFT
        sheet.row_dimensions[row].height = 24
        row += 1

    row += 1
    sheet.cell(row=row, column=1, value="字段说明").font = Font(name="Microsoft YaHei", size=12, bold=True, color="1F4E79")
    row += 1
    field_defs = [
        ("编号", "需求/Bug/体验问题编号；历史已修复项使用 H-xxx。"),
        ("类型", "需求 / Bug / 体验问题。"),
        ("名称", "需求名称、Bug 名称或体验问题名称。"),
        ("描述", "需求描述、Bug 现象及处理结果，或体验问题描述及处理结果。"),
        ("修复/实现的价值", "该事项解决的用户价值、体验价值或工程稳定性价值。"),
        ("是否获取zhengyang同意", "是 / 否 / 待确认。当前已执行项及 zhengyang 直接反馈项按已确认处理，其余未完成项待确认。"),
        ("历史项标识", "编号 H-xxx 为 2026-12-23 以来已修复/已闭环的历史 Bug 或体验问题。"),
        ("是否已经修复/实现完成", "是 / 部分 / 否。"),
        ("来源/备注", "记录来源文档、验证证据、限制和未完成原因。"),
    ]
    for key, value in field_defs:
        c1 = sheet.cell(row=row, column=1, value=key)
        c1.font = Font(name="Microsoft YaHei", size=10, bold=True)
        c1.fill = PatternFill("solid", fgColor="EAF1F8")
        c1.border = BORDER
        c1.alignment = Alignment(vertical="top", wrap_text=True)
        c2 = sheet.cell(row=row, column=2, value=value)
        c2.font = NOTE_FONT
        c2.border = BORDER
        c2.alignment = LEFT
        sheet.row_dimensions[row].height = 26
        row += 1

    # 统计
    main_type = Counter(r[1] for r in MAIN_ROWS)
    main_done = Counter(r[6] for r in MAIN_ROWS)
    main_agree = Counter(r[5] for r in MAIN_ROWS)
    hist_type = Counter(r[1] for r in HISTORY_ROWS)
    hist_done = Counter(r[6] for r in HISTORY_ROWS)

    row += 1
    sheet.cell(row=row, column=1, value="当前事项统计").font = Font(name="Microsoft YaHei", size=12, bold=True, color="1F4E79")
    row += 1
    sheet.cell(row=row, column=1, value="指标").font = Font(name="Microsoft YaHei", size=10, bold=True)
    sheet.cell(row=row, column=2, value="数量").font = Font(name="Microsoft YaHei", size=10, bold=True)
    row += 1
    stats = [
        ("总事项", len(MAIN_ROWS)),
        ("需求", main_type.get("需求", 0)),
        ("Bug", main_type.get("Bug", 0)),
        ("体验问题", main_type.get("体验问题", 0)),
        ("已修复/实现（是）", main_done.get("是", 0)),
        ("部分完成", main_done.get("部分", 0)),
        ("未修复/未实现（否）", main_done.get("否", 0)),
        ("已获取同意（是）", main_agree.get("是", 0)),
        ("待确认同意", main_agree.get("待确认", 0)),
    ]
    for key, value in stats:
        sheet.cell(row=row, column=1, value=key).font = NOTE_FONT
        sheet.cell(row=row, column=2, value=value).font = NOTE_FONT
        row += 1

    row += 1
    sheet.cell(row=row, column=1, value="历史已修复统计（已并入各分表）").font = Font(name="Microsoft YaHei", size=12, bold=True, color="1F4E79")
    row += 1
    sheet.cell(row=row, column=1, value="历史 Bug").font = NOTE_FONT
    sheet.cell(row=row, column=2, value=hist_type.get("Bug", 0)).font = NOTE_FONT
    row += 1
    sheet.cell(row=row, column=1, value="历史体验问题").font = NOTE_FONT
    sheet.cell(row=row, column=2, value=hist_type.get("体验问题", 0)).font = NOTE_FONT
    row += 1
    sheet.cell(row=row, column=1, value="历史已完成（是）").font = NOTE_FONT
    sheet.cell(row=row, column=2, value=hist_done.get("是", 0)).font = NOTE_FONT
    row += 1

    # 来源
    row += 1
    sheet.cell(row=row, column=1, value="来源文档").font = Font(name="Microsoft YaHei", size=12, bold=True, color="1F4E79")
    row += 1
    sources = [
        "2026-12-24 zhengyang 直接反馈（BUG-009/BUG-010/REQ-08/UX-007）",
        "docs/review-20261223.md",
        "artifacts/verify-20261223/report.md",
        "artifacts/verify-20261224/report.md",
    ]
    for source in sources:
        sheet.cell(row=row, column=1, value=source).font = NOTE_FONT
        row += 1

    # 待验证
    row += 1
    sheet.cell(row=row, column=1, value="仍待真机验证").font = Font(name="Microsoft YaHei", size=12, bold=True, color="1F4E79")
    row += 1
    verify_items = [
        "B站扫码登录最终完成，以及登录后的账号切换",
        "B站“退出登录”实际点击后的账号切换和状态清理",
        "竖屏视频打开评论后的完整画面与布局",
        "分享按钮复制链接的完整链路",
        "B站弹幕真实发送",
        "抖音弹幕真实发送",
        "长时间连续播放、连续滑动的稳定性",
        "长时间挂直播、直播全屏与键盘输入弹幕的稳定性",
        "native image buffer 错误日志的长时间压测结果",
    ]
    for item in verify_items:
        sheet.cell(row=row, column=1, value="☐").font = NOTE_FONT
        c = sheet.cell(row=row, column=2, value=item)
        c.font = NOTE_FONT
        c.alignment = LEFT
        row += 1
    sheet.cell(row=row, column=1, value="注").font = Font(name="Microsoft YaHei", size=10, bold=True)
    note = sheet.cell(row=row, column=2, value="以上验证项不单独计入 31 项当前事项，验证发现问题后再转为 Bug/需求/体验问题。")
    note.font = NOTE_FONT
    note.alignment = LEFT
    row += 1


def main():
    if OUT.exists() and os.environ.get("FORCE_REBUILD_XLSX") != "1":
        raise SystemExit(
            "Refusing to overwrite the existing workbook. The workbook is the current source of truth; "
            "edit it directly, or set FORCE_REBUILD_XLSX=1 only after syncing this script with the workbook."
        )
    wb = Workbook()

    requirement_rows = [r for r in MAIN_ROWS if r[1] == "需求"]
    bug_rows = [r for r in MAIN_ROWS if r[1] == "Bug"] + [r for r in HISTORY_ROWS if r[1] == "Bug"]
    ux_rows = [r for r in MAIN_ROWS if r[1] == "体验问题"] + [r for r in HISTORY_ROWS if r[1] == "体验问题"]

    sheets = [
        ("需求", requirement_rows, "1F4E79"),
        ("Bug", bug_rows, "C00000"),
        ("体验问题", ux_rows, "BF8F00"),
    ]
    for title, rows, color in sheets:
        ws = wb.create_sheet(title)
        ws.sheet_properties.tabColor = color
        for row in rows:
            ws.append(row)
        style_table(ws, rows)

    note = wb.create_sheet("说明")
    note.sheet_properties.tabColor = "A6A6A6"
    style_note_sheet(note)

    wb.remove(wb["Sheet"])
    wb.active = wb["需求"]
    wb.properties.title = "ToMuch 需求 / Bug / 体验问题分表"
    wb.properties.subject = "需求、Bug、体验问题迁移与状态跟踪"
    wb.properties.creator = "ToMuch"
    wb.properties.description = "2026-12-24 汇总；按类型分为需求、Bug、体验问题三个 sheet，另含说明页；共 52 项（当前 31 + 历史已修复 21）。"

    OUT.parent.mkdir(parents=True, exist_ok=True)
    wb.save(OUT)
    print(f"written: {OUT}")
    print(f"requirements: {len(requirement_rows)}, bugs: {len(bug_rows)}, ux: {len(ux_rows)}")


if __name__ == "__main__":
    main()
