# ESFMA — Mac 应用外置存储

**把应用的资料移到外置存储器。继续使用应用。应用本身留在 Mac 上。**

[English](../README.md) · 简体中文 · [日本語](README.ja.md) · [한국어](README.ko.md) · [हिन्दी](README.hi.md) · [Deutsch](README.de.md) · [Русский](README.ru.md)

<a href="../../releases/latest"><img src="https://img.shields.io/badge/%E4%B8%8B%E8%BD%BD-macOS-2f81f7?style=for-the-badge&logo=apple&logoColor=white" alt="下载 macOS 版"></a>

需要 macOS 13 或更新版本。免费。外置存储器为 APFS 格式时效果最好。

![ESFMA 主窗口](screenshots/app-zh-Hans.png)

## 它能做什么

- 显示 Mac 上的每个应用，以及它保存资料的位置。
- 把你选择的资料文件夹移到外置存储器。
- 有两种移动方式：**Transfer to USB**“链接”和 **Mount on USB**“APFS 卷”。
- 用 **(Recommended)** 标出最适合这个应用的按钮。
- **Bring back to Mac** 把资料移回 Mac，并删除外置存储器上的副本。
- **Move app to USB** 把应用本身移到外置存储器。
- **Re-sign App** 去掉 Mac 应用的 App Store 沙盒。
- 第一次打开时显示简短指南。按 **How it works** 可以再次查看。

## 使用方法

1. 插上外置存储器，然后退出要移动的应用。
2. 在左边的列表里选择应用。
3. 在文件夹列表里选择要移动的文件夹。如果一个都不选，ESFMA 会使用这个应用的全部本机数据文件夹。
4. 按标有 **(Recommended)** 的按钮。

![ESFMA 使用说明](screenshots/how-it-works-zh-Hans.png)

## 用 Transfer 还是 Mount？

| | Transfer to USB | Mount on USB |
| --- | --- | --- |
| 做什么 | 把文件夹复制到外置存储器，并在原位置留下链接。 | 在外置存储器上为每个文件夹新建一个 APFS 卷，并挂载到原来的文件夹路径。 |
| 最适合 | 普通的 Mac 应用。 | 沙盒应用：App Store 应用和 PlayCover 游戏。 |
|外置存储器格式 | 任意格式。 | 只支持 APFS。 |
| 拔掉外置存储器 | 应用找不到这些文件夹。 | 要先弹出外置存储器，否则资料可能损坏。 |

链接指向沙盒应用容器之外，macOS 会阻止写入和删除。挂载的卷在同一个路径上，所以沙盒允许使用。

## 注意事项

- 移动资料前先退出应用。
- 应用使用资料时，外置存储器要保持插着。拔掉前请先弹出。
- 如果游戏能打开，但提示读取或删除资料出错，请用 **Mount on USB**。
- 有些文件夹需要“完全磁盘访问权限”。如果 ESFMA 读不到应用资料，请在 系统设置 → 隐私与安全性 → 完全磁盘访问权限 中打开 ESFMA。
- 应用只在本地签名（临时签名，未公证）。第一次打开时，请右键点按应用并选择 **打开**，或在 系统设置 → 隐私与安全性 中允许它。

## 下载

从 **[Releases](../../releases/latest)** 获取最新版本。

1. 在最新版本中下载 `ESFMA-macOS.zip`。
2. 解压。
3. 把 `ESFMA.app` 移到“应用程序”文件夹并打开。

推送版本标签（例如 `v0.1.0`）后，GitHub Actions 会自动生成发布版本。

## 从源码构建

需要 macOS 13 或更新版本，以及 Xcode 命令行工具（`xcode-select --install`）。

```bash
git clone <你的仓库地址>
cd <仓库文件夹>
scripts/build.sh
open dist/ESFMA.app
```

构建成功时会输出 `Built .../dist/ESFMA.app`。构建失败不会替换正在使用的应用。

## 开发者须知

- 用 Objective-C 和 AppKit 编写，没有第三方库。
- 设置保存在 `~/Library/Application Support/ESFMA/config.json`。
- 链接的资料放在 `<外置存储器>/ESFMA/<应用名>/<原路径>`。挂载的资料放在名为 `ESFMA <应用名>`（或 `ESFMA <应用名> <文件夹>`）的 APFS 卷上。
- `README.md` 和 `docs/` 里的翻译版本是给普通用户的简单说明。
