# MenuWish 应用图标

[查看全部 8 款](../IconStudies/03/overview.png) · [双版本对照](../IconStudies/03/comparison.png) · [离线放大预览](../IconStudies/03/index.html) · [生成记录](prompts.md)

翡翠原版和 7 款变体都提供 Sequoia 与 Tahoe 两种配置。A3、A4、F2、F4 沿用第二轮的设计。C1、C5、F1 沿用第一轮的设计。

MenuWish 的星芒标识由一颗主星和两颗小四角星组成。左上方的小星比右下方稍大。追星和星河倒影使用金色星芒，花蕊使用白色星芒。导出时检查较小的两颗星有没有被圆角裁掉或和光标连在一起。

## 切换与进度

| 累计使用次数 | 新增图标 |
| ---: | --- |
| 0 | 翡翠原版 |
| 5 | A3 荧光特写 |
| 20 | A4 奶油方鼠 |
| 50 | C1 追星 |
| 100 | F1 花蕊 |
| 200 | F4 叶上露珠 |
| 500 | F2 瓢虫 |
| 1000 | C5 星河倒影 |

「里程碑」按首次使用以来的累计次数解锁奖励。上方热力图仅展示含今天在内的近 365 天，周一为每列的第一天。格子由浅到深对应无记录、1–2 次、3–5 次、6–9 次和 10 次以上。将指针移到某一天可查看日期和次数。

进入「里程碑」时，若近 365 天没有每日记录，格子会从左向右依次闪亮，约 0.8 秒时到达今天。只要其中一天有记录，整张热力图就直接显示真实的使用分布，只有今天的外框会轻轻亮一次。开启系统的「减少动态效果」后，两种动效都会跳过。

主程序和访达扩展在本地按日计数，未使用的日期不占存储条目。扩展按实际拷贝日期记账，主程序合并新增次数。原有的无日期记录只计入累计总数。过期的每日数据在更新时移出，累计次数与解锁进度保留。

只能选择已解锁的图标，重新启动后保留选择。应用使用 [NSApplication.applicationIconImage](https://developer.apple.com/documentation/appkit/nsapplication/applicationiconimage) 更新运行中的图标，并通过 [NSWorkspace.setIcon](https://developer.apple.com/documentation/appkit/nsworkspace/seticon%28_%3Aforfile%3Aoptions%3A%29) 为可写的已安装应用设置访达图标。系统可能需要一点时间刷新启动台。选择「翡翠原版」会移除自定义图标。

系统将自定义图标写入应用包根目录的访达元数据，签名的 `Contents` 保持原样。已自定义的主程序可能无法通过 `codesign --verify --strict`，详见 [Apple QA1940](https://developer.apple.com/library/archive/qa/qa1940/_index.html)。打包使用干净的 Xcode 构建产物，并保留严格签名校验。更新后首次运行会重新应用已保存的图标。

## 适配方式

- 应用包的默认图标使用 [AppIcon2026Corners.icon](../../MenuWish/AppIcon2026Corners.icon/icon.json)。它保留翡翠原版的原始 PNG，使用图层缩放和位移避开素材自带的透明边距。Xcode 负责生成新系统的图标和旧系统的兼容资源。[Apple 的 Icon Composer 说明](https://developer.apple.com/documentation/xcode/creating-your-app-icon-using-icon-composer)
- 其余 7 张 `icon-*.png` 是 1254 × 1254 的方形母图，绘制范围铺到四角。运行时预览加载 `MenuWish/Resources/AppIcons` 下的 ICNS。
- `Sequoia` 供 macOS 15 和项目支持的更早版本使用。按 Sequoia 系统应用的实际轮廓与留白校准圆角和投影。
- `Tahoe` 供 macOS 26 及以上使用。按照 [Apple 的 Icon Composer 制作说明](https://developer.apple.com/documentation/xcode/creating-your-app-icon-using-icon-composer)，从方形图层渲染默认外观，再为 AppKit 添加透明留白。图标是静态渲染。该文件缺失时会回退至 Sequoia 版。
- 两套图标以相同的视觉尺寸为目标。依照本项目对系统图标的测量结果，在 1024 像素画布中，主体宽 824 像素，左右各留 100 像素。小尺寸按像素对齐。请勿将整张母图直接设为程序坞图标或重复缩小 ICNS。
- 每个 ICNS 包含 16、32、128、256 和 512 点的 1× 与 2× 图像。预览页面使用从 ICNS 导出的 PNG。64 点预览由 128 像素图像或更高分辨率图像缩放显示。
- 导出时，256 像素及以上的图层采用无损 JPEG 2000 压缩，小尺寸沿用 `iconutil` 的原始输出。脚本在写入项目之前逐一比对全部 160 张图的 sRGB 像素和透明度。AppKit 可能把大图层都识别成 1×，加载时由 `AppIconController` 恢复 2× 图层的显示尺寸。

## 重新导出

在装有 Xcode 26 和 Icon Composer 的 Mac 上，从项目根目录运行以下命令。默认 Xcode 路径为 `/Applications/Xcode.app`，可以通过 `DEVELOPER_DIR` 指定其他 Xcode 的 `Contents/Developer` 目录。

```sh
xcrun swift Scripts/generate-icon-variants.swift
./Scripts/test-features.sh
```

导出脚本写入两个系统目录中的 16 个 ICNS，分别包含 `icon-classic.icns` 和 7 个变体。日常构建直接复制图标资源，无需运行导出脚本。图标预览页为本轮导出的快照。
