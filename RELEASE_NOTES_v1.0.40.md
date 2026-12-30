# ToMuch v1.0.40（未签名版本）

本次更新重点解决视频流滑动时仍需要等待加载的问题，并收紧冷启动和异常恢复路径。

## 滑动直接出画

- 修复预渲染只发生在初始下一页的问题：滑动后新的下一页 rank 变为 1 时，会动态启动静音预渲染。
- 预渲染首帧到达后立即暂停并保留纹理首帧；页面切为 active 时恢复音量并直接播放。
- AVPlayer 缓冲策略调整为：
  - `preferredBufferDuration = 15`（15 秒缓冲）
  - `preferredBufferDurationForPlaying = 1`（避免 B 站大文件默认起播水位过高，预渲染迟迟不出首帧）
- 保留激活后 350ms 再 seek、1.2 秒快速重启兜底。
- 启动后仍保留 1 个 preload 槽，让首屏和下一页面尽早开始准备。

## B 站视频

- 推荐流已有 cid 时直接复用，跳过多一次 `/x/web-interface/view` 请求。
- B 站直链缓存 30 分钟，失效后自动重新解析。
- 多个 CDN 候选进行首段 64KB 吞吐竞速。
- 播放异常恢复时强制刷新已签名直链。

## Feed 预加载与渲染

- HAP Feed 使用纹理预加载路径：向前预加载 3 页，不再保留 behind 页的旧纹理 surface。
- 减少快速滑动时旧 surface 与当前视频争夺解码资源。
- 日志中 40601000、已确认可忽略的引擎诊断日志已清理。
- HAP 构建增加 `libflutter.so` 检查，避免生成缺少运行时库的安装包。

## 验证

- 稳态连续 10 次滑动：预渲染 9–10 页，切换首帧 0ms；首页约 100ms。
- 启动等待 15 秒后再滑动：滑动页面未出现 watchdog、recover_error。
- 当前进程 40601000 与 Flutter engine ERROR 均为 0。
- 冷启动首屏约 0.9–1.7 秒，启动后 2 秒内立即连续滑动时前两页仍可能准备不足。

## 安装说明

- 本 Release 仅提供**未签名**安装包，不包含证书、私钥、keystore 或签名配置。
- HAP 请自行签名后安装，或按你的 HarmonyOS 安装流程处理。
- Android APK 为 arm64-v8a 未签名包；可通过卓易通安装流程或自行签名后安装。
- 签名与安装由使用者自行完成，仓库不保存任何签名材料。

## 下载文件

- `tomuch-android-release-unsigned.apk`
- `tomuch-release-unsigned.hap`
