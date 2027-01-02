# MenuWish 应用图标

[矢量母版](MenuWish.svg) · [配色与图层导出](../../Scripts/render-icon.cjs) · [Icon Composer 文档](../../MenuWish/AppIcon2026Corners.icon/icon.json)

在「通用 → 应用图标」中选择青苹果、柑橘、晴空、紫藤或蜜桃。五种颜色共用相同的鼠标轮廓、滚轮和一大两小三颗星。默认使用青苹果。切换图标不依赖使用次数。升级时，应用将旧选择映射到新配色，保留累计次数，不再记录每日数据。

## 两种系统样式

- 青苹果在 macOS 13–15 使用传统图稿，保留圆角和投影，外沿没有玻璃高光。在 macOS 26 和 27 使用 [Icon Composer](https://developer.apple.com/documentation/xcode/creating-your-app-icon-using-icon-composer) 的原生图层。渐变 SVG 铺满画布，鼠标为透明 PNG，外框高光和遮罩由系统渲染。
- 另外四种配色通过 AppKit 设置。macOS 15 及更早版本使用带透明留白和圆角的传统图标。macOS 26 和 27 使用 Icon Composer 导出的默认外观位图。自定义图标为静态图，不包含默认图标的动态材质。
- 传统样式从 2048 像素矢量渲染结果缩放。两套配色图的 1024 像素画布均保留 824 像素主体，16 和 32 点的留白按像素对齐。每套包含 16、32、128、256、512 点的 1× 和 2× 表示。256 和 512 像素图各复用一次，16 点的 2× 与 32 点的 1× 分开保存。
- 青苹果的旧版图标目录用 8 张无损 PNG 覆盖 10 个规格。128 点的 2× 与 256 点的 1× 共用一张图，256 点的 2× 与 512 点的 1× 也共用一张图。导出时一并无损压缩 Icon Composer 的鼠标图层。
- 其余四个配色每色一个二进制属性列表，按尺寸成对存放两种系统样式的无损 WebP。导出时为小图比较多种无损编码，保留最小的一份。应用仅解码当前系统的图标。预览只加载 64、128、256 像素图。选中时复用这三张位图，只加载其余五张，后续预览直接使用完整图标。

运行中的图标由 [NSApplication.applicationIconImage](https://developer.apple.com/documentation/appkit/nsapplication/applicationiconimage) 更新。已安装且可写的应用通过 [NSWorkspace.setIcon](https://developer.apple.com/documentation/appkit/nsworkspace/seticon%28_%3Aforfile%3Aoptions%3A%29) 同步访达。切回青苹果时移除自定义图标，macOS 26 及以上将 Dock 图标还原为系统渲染。系统图标缓存可能延迟刷新。Xcode 构建目录中的应用不会被写入访达自定义图标，以保持用于分发的签名资源干净。

## 同一个包中的默认图标

Xcode 26.3 会优先使用 `.icon`，自动生成的旧版兼容图也带高光。主应用通过 [Scripts/actool](../../Scripts/actool) 调用 Xcode 的图标编译器两次，分别得到原生图层和传统图稿。在签名前合并到同一份 `Assets.car`，另用传统图稿生成配套的 `.icns`。运行时不需要合成图片或写入默认图标。

合并依赖 Xcode 未公开的资源目录格式。构建时检查目录结构，并用 Xcode 自带的 `assetutil` 校验结果。macOS 15 自带的旧版工具无法识别新版图层，所以校验使用 Xcode 中随 iPhoneOS SDK 提供的版本。升级 Xcode 后应核对旧系统的 10 个规格，以及新版的浅色、深色和着色图层。要对比 Xcode 默认构建结果，可在 `xcodebuild` 命令中指定 `ASSETCATALOG_EXEC=actool`。

## 从母版重新导出

日常构建只需要 Xcode。修改图稿后，在装有 Xcode 26.3、Node.js 和 Python 3 的 Mac 上，从项目根目录执行下列命令。导出依赖只放在 build 目录内。

```sh
python3 -m venv build/icon-venv
build/icon-venv/bin/python3 -m pip install Pillow==11.3.0 pyoxipng==9.1.1
npm install --prefix build/icon-tools --no-save @resvg/resvg-js@2.6.2
PATH="$PWD/build/icon-venv/bin:$PATH" NODE_PATH="$PWD/build/icon-tools/node_modules" \
  xcrun swift Scripts/generate-icon-variants.swift
./Scripts/test-features.sh
```

使用其他版本的 Xcode 时，可通过 DEVELOPER_DIR 指定其 Contents/Developer 目录。导出时逐字节校验无损编码前后的 RGBA。AppKit 测试检查四个自定义配色的 80 个表示、留白、内容摘要、预览缓存与访达切换。更改图稿或工具链后先核对导出图，再决定是否更新摘要。
