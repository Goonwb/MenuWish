<p align="center">
  <img src="docs/images/menuwish-icon.png" width="112" alt="MenuWish 图标">
</p>

<h1 align="center">MenuWish</h1>

<p align="center">
  <strong>让 Finder 右键菜单随你所愿。</strong>
</p>

<p align="center">
  一款轻量、优雅的 Finder 右键菜单扩展。
</p>

<p align="center">
  中文 · <a href="README.en.md">English</a>
</p>

<p align="center">
  <a href="https://github.com/Goonwb/MenuWish/releases">下载</a>
  ·
  <a href="LICENSE">MIT License</a>
  ·
  <a href="https://github.com/Goonwb">作者</a>
</p>

## 功能

- **新建文件**　支持纯文本、Markdown、Numbers、Pages、Keynote、Word、Excel 和 PowerPoint。重名时自动编号，不覆盖已有文件。
- **进入终端**　在当前文件夹打开 Terminal。
- **拷贝路径**　拷贝所选文件或文件夹的路径。未选中任何项目时，拷贝当前文件夹的路径。

## 界面预览

### 通用

MenuWish 可显示在菜单栏、Dock 或两者中，也可完全隐藏。完全隐藏时，关闭最后一个窗口即退出主程序，可通过聚焦搜索重新打开设置。Finder 操作仍可按需启动主程序。语言和外观均可跟随系统。

<p align="center">
  <img src="docs/images/general-zh-CN.webp" alt="Finder 扩展授权状态、应用偏好与更新设置" width="820">
</p>

### 菜单功能

选择常用操作并调整顺序。菜单支持平铺、合并到 MenuWish 子菜单，或按「新建文件」和「常用工具」分类。

<p align="center">
  <img src="docs/images/actions-zh-CN.webp" alt="合并模式下的 Finder 右键菜单预览和各项功能开关" width="820">
</p>

### 里程碑

热力图展示最近 365 天的使用记录。翡翠原版默认可用，另外 7 款图标按首次使用以来的累计次数解锁。使用统计仅保存在本机。

<p align="center">
  <img src="docs/images/milestones-zh-CN.webp" alt="近一年使用热力图和已全部解锁的 8 款应用图标" width="820">
</p>

## 安装与授权

适用于 macOS 13.0 及以上版本。

1. 从 [GitHub Releases](https://github.com/Goonwb/MenuWish/releases) 下载并打开 `.dmg`。
2. 将 **MenuWish** 拖入「应用程序」并打开。
3. 在「通用」中点击「授权」，然后在「文件提供程序」中启用 **MenuWish**。

当前版本尚未公证，首次打开时可能需要在 macOS 安全设置中手动允许。

<details>
<summary>从源码构建与打包</summary>

项目使用 Swift 6，已在 Xcode 26.3 上验证。日常构建直接使用仓库中的图标资源。如需重新导出，请参阅[应用图标说明](Design/AppIconVariants/README.md)。

### 本地安装

```zsh
chmod +x Scripts/install-local.sh
./Scripts/install-local.sh
```

脚本会将 Release 版安装到 `/Applications`，注册扩展并重启 Finder。

### 手动编译

```zsh
xcodebuild \
  -project MenuWish.xcodeproj \
  -scheme MenuWish \
  -configuration Release \
  -derivedDataPath build \
  build

open build/Build/Products/Release/MenuWish.app
```

### 打包

运行 `./Scripts/package.sh` 生成 DMG 和 ZIP 安装包。需要 Python 3.9 或更高版本，首次打包需联网下载依赖。

</details>

## 许可证

MenuWish 基于 [MIT License](LICENSE) 开源。

功能图标来自 MIT 许可的 [Hugeicons Stroke Rounded](https://github.com/hugeicons/hugeicons)，Markdown 图标为同风格自绘。详见[图标来源与署名](Shared/MenuIcons/README.md)。
