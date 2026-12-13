# App 图标 · 补位

`万能GPS补全` 的图标方向：一张拍立得，被一枚打了勾的定位针标记。

| 文件 | 用途 |
|---|---|
| `AppIcon-Light.svg` | 主图标。深青底，1024×1024，不透明 |
| `AppIcon-Dark.svg` | 深色版。透明背景，交给系统深色衬底 |
| `AppIcon-Tinted.svg` | 着色版。灰度图，系统再上色 |

实际打包用的 PNG 在：

`GPSFill/GPSFill/Assets.xcassets/AppIcon.appiconset/`

## 颜色

| 名称 | 色值 |
|---|---|
| 深青底 | `#081725` → `#0A2E3B` → `#0A4A48` |
| 雾蓝高光 | `#7DD3FC`（左上） |
| 薄荷高光 | `#5EEAD4`（右下） |
| 珊瑚红 | `#FFA66E` → `#F84B69` |
| 照片青 | `#12717B` → `#062631` |
| 米白 | `#FFF7E9` |

## 注意

- 主图标（Light）必须不透明、1024×1024，否则 App Store 校验会报 90717。
- 深色图标按 Apple 的建议留透明背景，让系统的深色衬底透出来。
- 着色图标是灰度图，Xcode 里对应 `luminosity / tinted`。
