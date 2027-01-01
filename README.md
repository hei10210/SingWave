# 声浪 K 歌 (SingWave)

原生 SwiftUI K 歌 IPA：采集 iPhone 麦克风人声（10 段均衡器 + 混响 + 回声），与 QQ 音乐伴奏实时混合后输出到蓝牙音箱（A2DP 立体声高音质）。

## 功能

- **K 歌混音引擎**：`AVAudioEngine` 双链路混音
  - 人声链：内置麦克风 → 10 段图形 EQ → 混响 → 回声 → 人声增益
  - 伴奏链：本地播放器 → 升降调（-6 ~ +6 半音）→ 10 段 EQ → 伴奏增益
  - 输出链：默认使用手机内置麦克风收音 + `.allowBluetoothA2DP`，避免蓝牙音箱落入 HFP 通话窄带模式；可在「我的」中切换优先蓝牙耳机麦克风
- **QQ 音乐数据链路（参考 Folia）**
  - 直连匿名 `musicu`：`music.search.SearchCgiService / DoSearchForQQMusicLite`（`search_type: 7`、`qqmusiclight` comm）搜索；`music.musichallSong.PlayLyricInfo / GetPlayLyricInfo` 拉取 QRC 并逐位 DES + zlib 解密，解析逐字时间轴（字在 `(start,dur)` 前格式）；`vkey.GetVkeyServer / CgiGetVkey` 两段式文件名批量直连取免费歌曲链接
  - Folia 后端 `@yakult-green-tea/qq-music-api`：支持自建后端地址（Vercel / Cloudflare `/api/qq` 或局域网电脑服务），提供 QQ音乐 App / 手机 QQ / 微信扫码登录、`/getMusicPlay/:songmid` 会员与高音质链接、`/user/playlist`、`/user/liked-songs`、`/user/daily-songs`、排行榜与推荐歌单
- **K 歌舞台**：模糊封面氛围背景、逐字发光歌词自动居中、点击歌词跳转、快捷混响/升降调/清唱/人声开关、播放队列
- **调音台**：10 段竖向 EQ、6 种人声音色预设、5 种伴奏 EQ 预设、混响与回声参数、实时电平表、歌词延迟补偿

## 安装与使用

1. 在 GitHub Release 下载 `SingWaveKaraoke-unsigned.ipa`（未签名）。
2. 使用 SideStore / LiveContainer / iloader 等自签工具安装（Bundle ID `com.singwave.karaoke`）。
3. 蓝牙音箱与手机正常配对（A2DP），在「音频输出」或系统控制中心选择蓝牙音箱。
4. 不登录也能直接搜索、听非会员歌曲；VIP / 高音质与个人歌单：在局域网同一 Wi-Fi 下启动本项目的 `qq-music-api` 后端，App「我的」页面填入 `http://<电脑局域网IP>:3200` 后扫码登录。

## 本地构建

macOS + Xcode 16：

```bash
brew install xcodegen
xcodegen generate
xcodebuild -project SingWave.xcodeproj -scheme SingWave -sdk iphoneos -configuration Release CODE_SIGNING_ALLOWED=NO build
```

GitHub Actions 已配置 `.github/workflows/build-ipa.yml`：自动跑模拟器单测（含 Folia 原版 QRC 解密 SHA256 对拍），构建未签名 IPA 并上传到 Release。
