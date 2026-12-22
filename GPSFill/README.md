# 万能GPS补全 · GPSFill

iOS App。用相册里带定位的照片/视频当参考（后台轨迹可选）；开启轨迹后本机轨迹优先，没有轨迹结果时才用相册参考。你勾选缺位置的文件，把地点补进相册信息里。

**只改相册数据库，不动照片/视频文件本身。**

方案见 [`../docs/方案设计.md`](../docs/方案设计.md)（已定稿）。

---

## 现在是什么状态

**1.0**（2026-12-13，2026-12-19 新增参考照片、可选定位、时间校准）

✅ 照片权限即可用；后台轨迹可选，拒绝定位也能靠带定位的照片或手动指定地点
✅ 相册里已有位置的照片和视频当作参考锚点；只改缺位置的文件，已有 GPS 永不覆盖
✅ 匹配来源隔离：本机轨迹优先，没有轨迹结果时才用相册参考照片，互不切断停留段
✅ 时间校准：整体平移缺位置照片的时间，地图上预览某一天的匹配结果，缩略图可点开看原图/匹配结果
✅ 扫描相册 → 时间匹配 → 勾选 → **写入相册** → 撤销 → 补全记录
✅ 指定地点：边打边联想的地名搜索 + 地图拖准星 + 常去地点，参考位置补不了的历史文件用它
✅ 轨迹明细：路线图（按时间连线、跨天空档自动断开）+ 按天分组的列表
✅ 视频详情页可直接播放；详情页支持「只补这一张」
✅ 写完/撤销后局部更新，不再全量重扫相册；匹配跑在后台
✅ 数据安全：撤销前校验位置是否被改过、建库异常不再静默降级、隐私清单与应用内隐私政策
✅ 单元测试（Matcher / FrequentPlaces / Quota）+ GitHub Actions 编译与测试

✅ 支持站已就位：https://hongpuwu.github.io/gpsfill/ （隐私政策 / 帮助 / 反馈）

✅ 国际化：界面文案走 String Catalog，中英两套；权限说明和 App 名也是（英文名 `GPS Fill`）

✅ 付费：免费最多 100 张，完整版一次买断（非消耗型 `com.hongfeng.gpsfill.pro`，¥38 / $5.99）；免费计数双写 UserDefaults + Keychain，卸载重装不重置

✅ 本地 App Store 上架包已备（中英截图、App Preview、2–3 分钟审核演示、商店文案、ASO、审核备注）：[`../app-store/README.md`](../app-store/README.md)

⬜ 上架前还差：App Store Connect 里创建 App 记录和内购商品、上传公开演示视频并回填链接、提交审核、国内区 ICP 备案

**能真正补了。** 写入只改相册数据库里的位置字段，照片和视频的文件本身一个字节都不动。

---

## 怎么装到手机上

### 1. 打开工程

```
open GPSFill/GPSFill.xcodeproj
```

### 2. 选设备 → 运行

Xcode 顶部设备栏选 **BHiPhone**，按 `⌘R`。

> 第一次可能弹「开发者模式未开启」或「描述文件未信任」，见下面「常见错误」。

### 3. 手机上授权

1. **照片**：选「完全访问」（只选「选中的照片」看不到全部）
2. **定位（可选）**：不授权也能用。首次引导页有「开启后台轨迹」按钮，可以跳过；首页也有入口。先允许「使用期间」，再在紧接着的升级框里选「始终允许」；只选「使用期间」的话，关掉 App 就断。

### 4.（可选）让它记一会儿

想用轨迹自动补的话，带着手机出门走一趟（走路、坐车都行）。系统会在移动约 500 米、或进出常去地点时叫醒 App 记一个点。

- 状态栏偶尔出现定位箭头闪几秒 = 正常
- **不会**出现蓝色常驻横条（除非你手动切到「高精度」模式）

回来看首页「轨迹采集」的数字涨了，就说明采集通了。

不开启定位也可以：相册里带定位的照片会当参考；对不上的文件在「没匹配的」里，可以手动指定地点或做时间校准。

### 5. 补位置

首页数字 → 点卡片 → 列表里每条都给了：缩略图、时间、建议地名、置信度颜色。

| 颜色 | 含义 |
|---|---|
| 🟢 很可能 | 时间落在停留段里，或前后两个点夹得很近 |
| 🟠 可能 | 单侧有记录，时间差 10 分钟以内 |
| （灰） | 附近没有可用参考位置 → 进「没匹配的」列表 |

高置信和中置信默认已经勾上了。核对一下地点对不对，然后：

- **地点对** → 点右下角「补全 N 个」
- **地点不对 / 根本没匹配上** → 点「指定地点」：
  - 在搜索框打地名，从结果里选
  - 或者拖地图，把中间的准星对准目标（放太大看不清街道时不会让你确认）
  - 最后点「把 N 个补到这里」

补完屏幕上会浮出一条「已补全 N 个 · 撤销」，8 秒内可以点撤销。之后随时能在首页「已补全 N 个」里整批撤。

### 6. 时间不对？先校准

跨时区、相机没改时间或者时钟漂移，会让整批照片的位置错位。点首页右上角的时钟（或 设置 → 扫描 → 时间校准），匹配时把缺位置照片的时间整体往前往后调；地图会按所选日期预览匹配结果，下方缩略图点开能看原图、偏移后的匹配时间和匹配结果。参考照片和轨迹保持原时间，文件里的拍摄时间也不改，调好后点「应用」。

### 7. 历史照片怎么办

后台轨迹是从装好 App 那天才开始记的，但相册里带定位的照片也会当参考，更早的文件也可能自动匹配到一部分。剩下没匹配的在首页「没匹配的」里：

1. 首页点「没匹配的」
2. 顶上「全部时间」→ 选一段日期（比如某次出行的 3 天），列表会立刻收窄
3. 「全选本天」或「全选」
4. 左下「指定地点」→ 搜地名或在地图上拖准星 → 「把 N 个补到这里」

相机时间不对的话，再回到第 6 步先做时间校准。

一次处理一段时间的，别图省事全选三年——那会把所有照片塞到同一个坐标上。

---

## 命令行构建 / 装真机

先拿到设备 UDID（插上线后二选一）：

```bash
xcrun devicectl list devices        # 看 Identifier 那一列
system_profiler SPUSBDataType | grep -A2 "iPhone"   # 或者这里
```

需要先让 `xcodebuild` 找到 Xcode（本机默认指向 CommandLineTools）：

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
```

```bash
# 编到真机
xcodebuild -project GPSFill/GPSFill.xcodeproj -scheme GPSFill \
  -configuration Debug \
  -destination 'platform=iOS,id=<你的设备UDID>' \
  -derivedDataPath /tmp/gpsfill-device -allowProvisioningUpdates build

# 装上去
xcrun devicectl device install app --device <你的设备UDID> \
  /tmp/gpsfill-device/Build/Products/Debug-iphoneos/GPSFill.app

# 启动（手机必须已解锁）
xcrun devicectl device process launch --device <你的设备UDID> com.hongfeng.gpsfill
```

模拟器：

```bash
xcodebuild -project GPSFill/GPSFill.xcodeproj -scheme GPSFill \
  -sdk iphonesimulator -configuration Debug \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath /tmp/gpsfill-dd build CODE_SIGNING_ALLOWED=NO
```

跑单元测试（匹配算法、常去地点聚类）：

```bash
xcodebuild test -project GPSFill/GPSFill.xcodeproj -scheme GPSFill \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
  -derivedDataPath /tmp/gpsfill-dd CODE_SIGNING_ALLOWED=NO
```

推上去后 GitHub Actions 也会跑一遍编译 + 测试（`.github/workflows/ios.yml`）。

---

## 代码结构

| 文件 | 干什么 |
|---|---|
| `GPSFillApp.swift` | 入口、`AppDelegate`（后台唤醒时先准备好采集器）、`RootView`、调试直达 |
| `Models.swift` | `Anchor` / `TagOperation`、`ScanRange`、`TrackMode`、`Persistence`（含存储状态）、`GPSFillSchemaV1` 迁移计划 |
| `Permissions.swift` | 照片（必需）/ 定位（可选）授权状态与「授权 or 去设置」的统一入口 |
| `TrackRecorder.swift` | 显著位置变化 + 停留点 + 唤醒补定位，去重与 90 天降采样 |
| `ScanService.swift` | 相册扫描（含参考锚点）、`MediaLibrary`（匹配结果、时间偏移、增量刷新、相册变化监听） |
| `Matcher.swift` | 时间 → 参考位置的匹配规则（停留段 / 插值 / 单侧最近点） |
| `TimeOffset.swift` | 照片时间偏移的存取/显示，以及「本机轨迹优先、相册参考兜底」的两份匹配器组装 |
| `TimeOffsetView.swift` | 时间校准页：调整偏移、按天在地图上预览结果、应用 |
| `LocationWriter.swift` | 分批写入、整批/单条撤销、撤销前的位置校验 |
| `PlaceNameCache.swift` | 坐标反查地名，内存 + 落盘缓存，防抖写盘 |
| `HomeView.swift` | 首页：可补全卡片、可选定位入口、时间校准入口、最近补全、轨迹状态 |
| `SelectView.swift` | 候选列表：多选、按天分组、日期筛选、底部操作栏、时间校准入口 |
| `MediaRowView.swift` | 列表行、缩略图加载、视频播放器 |
| `MediaDetailView.swift` | 详情：预览/播放、置信度、坐标、单张指定地点 |
| `TrackLogView.swift` | 轨迹明细：路线图 + 按天列表 |
| `DateRangeSheet.swift` | 日期范围筛选 |
| `PlacePickerView.swift` | 指定地点：搜索联想、地图拖准星、常去地点 |
| `FrequentPlaces.swift` | 从轨迹聚类出常去地点 |
| `HistoryView.swift` | 补全记录、批次详情、撤销 |
| `SettingsView.swift` | 设置页：权限、可选后台轨迹、时间校准、购买 |
| `PrivacyPolicyView.swift` | 应用内隐私政策 |
| `PrivacyInfo.xcprivacy` | 隐私清单（不追踪、不收集，声明 UserDefaults） |
| `Localizable.xcstrings` | 界面文案（zh-Hans 为源语言 + en），300+ 条 |
| `InfoPlist.xcstrings` | 权限说明、App 显示名的英文版 |
| `FeedbackMail.swift` | 「设置 → 反馈」：拼 `mailto:`，把版本、机型、权限状态填进草稿。App 不上传任何东西 |
| `GPSFillTests/` | 单元测试：`Matcher`（含参考照片/时间偏移/CLVisit 停留区间）、`FrequentPlaces`、`Quota`，共 29 个 |

## 常见错误

| 现象 | 怎么办 |
|---|---|
| `xcode-select: error: tool 'xcodebuild' requires Xcode` | `export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` |
| 手机上启动报 `profile has not been explicitly trusted` | 设置 → 通用 → VPN 与设备管理 → 开发者 App → 信任 |
| 报 `Communication with Apple failed` / `no devices ... provisioning profile` | 用上面带 `-destination ... id=<UDID>` + `-allowProvisioningUpdates` 的命令行构建，会自动注册设备 |
| 7 天后 App 打不开 | 免费签名的有效期是 7 天，重新 Run 一次覆盖安装即可（App 里的轨迹数据不会丢） |
| `devicectl launch` 报 `Locked` | 手机锁屏了，解锁后再启动 |
| 轨迹一直是 0 | 想让轨迹有数字：检查定位是不是「始终允许」，再带着手机走远一点（要真实的位移，超过 500m）。只想补位置的话，用相册参考照片或手动指定地点即可 |

---

## 轨迹数据在哪

App 沙盒 `Library/Application Support/default.store`（SwiftData）。

想清空重来：App 里首页 →「看轨迹明细」→ 右上角「清空」。

---

## 真机调试小工具（只在 Debug 包里）

iOS 没法用命令行点屏幕。要核对某个页面的真实渲染，直接用环境变量把 App 启动到那一页：

```bash
DEVICECTL_CHILD_GPSFILL_SHOW=list xcrun devicectl device process launch \
  --device <你的设备UDID> --terminate-existing com.hongfeng.gpsfill
```

| 值 | 落到哪个页面 |
|---|---|
| `list`（或不填） | 能补的（候选列表） |
| `waiting` | 没匹配的 |
| `history` | 补全记录 |
| `place` | 指定地点（地图选点） |
| `timeoffset` | 时间校准（等扫描完再打开，带着最近一天的数据） |

Release 包里 `AppDebug.pendingScreen` 恒为 `nil`，这段入口会被编译掉，不会带上架。

另有几个 Debug 专用的环境变量：

| 变量 | 作用 |
|---|---|
| `GPSFILL_DEBUG_TIME_OFFSET=<分钟>` | 启动时把照片时间偏移设成指定值（负数为往前调），方便反复看地图预览 |
| `GPSFILL_DEBUG_PHOTO_PREVIEW=1` | 打开时间校准页后自动弹出第一张能匹配到的照片预览 |
| `GPSFILL_DEBUG_ONBOARDING=1` | 强制展示首次引导页（即使照片已授权），方便看引导文案和按钮状态 |
| `GPSFILL_DEBUG_SET_USED=<张数>` | 把免费额度已用数设成指定值 |
| `GPSFILL_DEBUG_RESET_QUOTA=1` | 清空免费额度计数（UserDefaults + Keychain） |
| `GPSFILL_DEBUG_PRO=1` | 强制显示已解锁 |

另有一个写入/撤销自检（同样是 Debug only）：

```bash
DEVICECTL_CHILD_GPSFILL_SELFTEST=1 xcrun devicectl device process launch ...
# 结果写到 App 沙盒 Documents/selftest.txt
```
