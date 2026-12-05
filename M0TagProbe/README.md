# M0 技术验证 App

这是一个**临时的验证工具**，不是产品。目的只有一个：搞清楚 iOS 到底能不能给「已存在的照片和视频」补 GPS，以及补完之后导出还在不在。

验证完就可以删掉，代码会复用进正式 App。

---

## 一、这个 App 验证了什么

| # | 问题 | 结果 |
|---|---|---|
| 1 | 能不能给相册里已存在的照片写位置 | ✅ 能（`PHAssetChangeRequest.location`） |
| 2 | 能不能给相册里已存在的视频写位置 | ✅ 能 |
| 3 | 写了之后，导出/分享出去文件里还在不在 | ❌ **不在**，只写进了数据库 |
| 4 | 能不能把 GPS 直接写进文件本身（照片） | ✅ 能，无损改写 EXIF，JPEG/PNG/HEIC 都通 |
| 5 | 能不能把 GPS 直接写进文件本身（视频） | ✅ 能，重封装不改画质 |
| 6 | Photos 导入带 GPS 的文件，会显示位置吗 | ✅ 会，照片和视频都会 |

> 结论：**「改数据库」和「改文件」是两件事，必须都做。**

---

## 二、在真机上跑（零基础版）

### 1. 打开工程

双击 `M0TagProbe.xcodeproj`。

### 2. 配置签名（只做一次）

1. 左边文件列表最上面点蓝色的 **M0TagProbe** 工程图标
2. 中间选 **TARGETS → M0TagProbe**
3. 点 **Signing & Capabilities** 标签
4. **Team** 下拉框里选你的名字（显示为 `你的名字 (Personal Team)`）
   - 如果下拉框是空的：点 `Add an Account...`，用 Apple ID 登录（免费，不用开发者账号）
5. 如果报错说 Bundle Identifier 被占用，把 **Bundle Identifier** 改成 `com.你的名字.m0tagprobe`

### 3. 连接 iPhone

1. 数据线连 Mac，iPhone 上点「信任此电脑」
2. iPhone 打开：`设置 → 隐私与安全性 → 开发者模式` → 打开 → 重启手机
3. Xcode 顶部工具栏的机型选择器里选你的 iPhone

### 4. 运行

点左上角 ▶️。

**第一次运行时，手机会拒绝打开，并提示「不受信任的开发者」**（免费 Apple ID 签名必然如此）。到手机上信任一次：

> `设置 → 通用 → VPN 与设备管理 → 开发者 App → 点你的 Apple ID（如 hpuwu@163.com）→ 信任`

信任之后回桌面点开 **「M0验证」** 图标即可。以后不用再信任。

---

### 5. 常见错误

**① `Communication with Apple failed` / `Your team has no devices from which to generate a provisioning profile`**

含义：这台 iPhone 还没注册进你的开发者账号，导致生成不了描述文件。

最省事的解法（已在本机验证有效）——在终端里跑一次，让 xcodebuild 自动注册设备 + 生成描述文件：

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
cd /Users/hongfeng/code/iosapp/M0TagProbe
xcodebuild -project M0TagProbe.xcodeproj -scheme M0TagProbe \
  -destination 'platform=iOS,id=<你的手机UDID>' \
  -derivedDataPath build-device \
  -allowProvisioningUpdates build
```

UDID 用 `xcrun devicectl list devices` 查。

图形界面的等价操作：

1. `Window → Devices and Simulators`，左边选中你的 iPhone
2. 等它把 **Preparing device for development** 跑完（几分钟，会有进度）
3. 回到 `Signing & Capabilities`，把 **Automatically manage signing** 取消勾选再勾回来，触发一次刷新

**② 装上了但打不开，报 `profile has not been explicitly trusted`**

就是上面「信任」那一步没做。

**③ 一个星期后 App 突然打不开了**

免费 Apple ID 的签名只有 **7 天有效期**。重新点一次 ▶️ 即可续上。这不是 bug。

---

## 三、怎么用（按顺序点 4 步）

### ① 授权

- 点「申请照片权限」，选 **完全访问**（不要选「有限访问」，否则只能看到一部分照片）
- 点「申请定位权限」，选 **使用 App 期间**

### ② 扫描

点「开始扫描相册」，下面会列出缺位置的照片和视频缩略图。**点一个选中**（想测哪个就选哪个）。

> 如果列表是空的：说明你相册里的照片都有位置了。先从相机/DJI 导一个没有 GPS 的文件进来。

### ③ 写入位置

点「给选中的视频写入当前位置」（或照片）。

写完打开系统「照片」App，找到那个文件，上滑看有没有地图。**这一步应该能看到地图。**

### ④ 导出检查（关键）

点「导出并检查选中的视频」。

日志里会告诉你两件事：

- 数据库层位置（应该有）
- 文件层位置（**大概率没有**，这就是 M0 要证明的问题）

然后点「分享导出文件」，AirDrop 到你 Mac 上，用下面的工具再验一次。

---

## 四、Mac 端验证工具

```bash
cd /Users/hongfeng/code/iosapp
swift tools/inspect_media.swift ~/Downloads/你的文件.mov
```

输出会直接告诉你文件里有没有 GPS。MAC 上能读到，就说明真的写进去了（不只是 iPhone 自己认）。

---

## 五、自动模式（开发者用）

```bash
# 全自动跑一遍：授权 → 扫描 → 写入 → 导出检查
xcrun simctl launch --console-pty booted com.hongfeng.m0tagprobe -autoprobe

# 只跑文件层：把 GPS 写进文件，产物在 App 沙盒 Documents/Geotagged
xcrun simctl launch --console-pty booted com.hongfeng.m0tagprobe -fileprobe

# 检查最近 8 个媒体的位置
xcrun simctl launch --console-pty booted com.hongfeng.m0tagprobe -checklatest
```

---

## 六、代码结构

| 文件 | 作用 |
|---|---|
| `M0App.swift` | 入口 |
| `ContentView.swift` | 界面（4 个步骤 + 日志） |
| `ProbeEngine.swift` | 全部验证逻辑：扫描、写数据库、改文件元数据、校验 |
| `LocationProvider.swift` | 申请定位权限 + 取一次坐标 |

关键实现都在 `ProbeEngine.swift` 里，标了 `MARK`，正式 App 会直接搬过去。
