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
- 其余 7 张 `icon-*.png` 是 1254 × 1254 的方形母图，绘制范围铺到四角。应用从 `MenuWish/Resources/AppIcons` 下的 8 个二进制属性列表（`icon-*.bin`）加载原版和变体。
- `Sequoia` 供 macOS 15 和项目支持的更早版本使用。按 Sequoia 系统应用的实际轮廓与留白校准圆角和投影。
- `Tahoe` 供 macOS 26 及以上使用。按照 [Apple 的 Icon Composer 制作说明](https://developer.apple.com/documentation/xcode/creating-your-app-icon-using-icon-composer)，从方形图层渲染默认外观，再为 AppKit 添加透明留白。图标是静态渲染。
- 两套图标以相同的视觉尺寸为目标。依照本项目对系统图标的测量结果，在 1024 像素画布中，主体宽 824 像素，左右各留 100 像素。小尺寸按像素对齐。请勿将整张母图直接设为程序坞图标或重复缩小 ICNS。
- 同一款图标的两个系统版本共用一份 Sequoia 底图。导出时按 RGBA 的每个字节计算 `(Tahoe - Sequoia - 1) mod 256`，让相同的透明度编码为 255，避免透明像素丢失颜色。底图和差值都使用无损 WebP。应用用系统 ImageIO 解码，Tahoe 逐字节加回差值与 1。
- 每个文件保存 8 对位图。256 和 512 像素各存一对，加载时为相同像素指定不同的显示尺寸，恢复 16、32、128、256 和 512 点的 1× 与 2× 图像。两张 32 像素图的留白不同，分别保留。里程碑的解锁提示和列表共用 64、128、256 像素的预览图。预览只缓存在内存中，选中后由完整图标替换。

## 重新导出

日常构建直接复制已生成的图标。更新母图时，在装有 Xcode 26 和 Icon Composer 的 Mac 上从项目根目录运行以下命令。可以通过 `DEVELOPER_DIR` 指定 Xcode 的 `Contents/Developer` 目录。Pillow 仅用于离线导出。

```sh
python3 -m venv build/icon-venv
build/icon-venv/bin/python3 -m pip install Pillow==11.3.0
PATH="$PWD/build/icon-venv/bin:$PATH" xcrun swift Scripts/generate-icon-variants.swift
./Scripts/test-features.sh
```

导出脚本逐字节验证两套 RGBA 数据后才写入项目。`Tests/AppKitChecks.swift` 以原版 ICNS 的 160 个显示规格为基准校验解码结果。只有在有意更换图稿、核对新图后，才应更新测试中的摘要。
