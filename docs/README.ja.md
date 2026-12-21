# ESFMA — Mac アプリの外部ストレージ

**アプリのデータを USB ドライブへ移します。アプリはそのまま使えます。アプリ本体は Mac に残ります。**

[English](../README.md) · [简体中文](README.zh-Hans.md) · 日本語 · [한국어](README.ko.md) · [हिन्दी](README.hi.md) · [Deutsch](README.de.md) · [Русский](README.ru.md)

<a href="../../releases/latest"><img src="https://img.shields.io/badge/Download-macOS-2f81f7?style=for-the-badge&logo=apple&logoColor=white" alt="macOS 版をダウンロード"></a>

macOS 13 以降。無料。APFS 形式の USB ドライブで最もよく動きます。

![ESFMA のメインウィンドウ](screenshots/app-ja.png)

## できること

- Mac のすべてのアプリと、データの保存場所を表示します。
- 選んだデータフォルダを USB ドライブへ移します。
- 移し方は 2 つあります：**Transfer to USB**（リンク）と **Mount on USB**（APFS ボリューム）。
- そのアプリに最適なボタンに **(Recommended)** と表示します。
- **Bring back to Mac** でデータを Mac に戻し、USB 側のコピーを消します。
- **Move app to USB** でアプリ本体を USB ドライブへ移します。
- **Re-sign App** で Mac アプリの App Store サンドボックスを外します。
- 初回起動時に短いガイドを表示します。**How it works** ボタンでもう一度開けます。

## 使い方

1. USB ドライブを接続し、移したいアプリを終了します。
2. 左のリストでアプリを選びます。
3. フォルダ一覧で移したいフォルダを選びます。何も選ばない場合は、Mac 内のすべてのフォルダが対象になります。
4. **(Recommended)** と書かれたボタンを押します。

![ESFMA の使い方](screenshots/how-it-works-ja.png)

## Transfer と Mount のどちらを使う？

| | Transfer to USB | Mount on USB |
| --- | --- | --- |
| すること | フォルダを USB ドライブへコピーし、元の場所にリンクを残します。 | フォルダごとに新しい APFS ボリュームを USB ドライブに作り、元のフォルダのパスにマウントします。 |
| 向いているアプリ | 通常の Mac アプリ。 | サンドボックスアプリ：App Store アプリと PlayCover のゲーム。 |
| USB ドライブの形式 | どの形式でも可。 | APFS のみ。 |
| USB ドライブを抜いたとき | アプリはそのフォルダを見つけられません。 | 先に取り出してください。データが壊れることがあります。 |

リンクはサンドボックスアプリのコンテナの外を指すため、macOS が書き込みと削除を止めます。マウントしたボリュームは同じパスにあるので、サンドボックスが許可します。

## 知っておくこと

- データを移す前にアプリを終了してください。
- アプリがデータを使っている間は、USB ドライブを接続したままにしてください。抜く前に取り出してください。
- ゲームは開けるのに、データの読み込みや削除でエラーが出る場合は **Mount on USB** を使ってください。
- フォルダによっては「フルディスクアクセス」が必要です。ESFMA がアプリのデータを読めない場合は、システム設定 → プライバシーとセキュリティ → フルディスクアクセス で ESFMA をオンにしてください。
- このアプリはローカル署名（アドホック署名、公証なし）です。初回起動時は、アプリを右クリックして **開く** を選ぶか、システム設定 → プライバシーとセキュリティ で許可してください。

## ダウンロード

最新版は **[Releases](../../releases/latest)** から入手してください。

1. 最新のリリースから `ESFMA-macOS.zip` をダウンロードします。
2. 展開します。
3. `ESFMA.app` をアプリケーションフォルダへ移して開きます。

バージョンタグ（例：`v0.1.0`）をプッシュすると、GitHub Actions がリリースを作ります。

## ソースからビルド

macOS 13 以降と Xcode Command Line Tools（`xcode-select --install`）が必要です。

```bash
git clone <リポジトリの URL>
cd <リポジトリのフォルダ>
scripts/build.sh
open dist/ESFMA.app
```

成功すると `Built .../dist/ESFMA.app` と表示されます。ビルドに失敗しても、動いているアプリは置き換わりません。

## 開発者向けメモ

- Objective-C と AppKit で書かれています。外部ライブラリは使っていません。
- 設定は `~/Library/Application Support/ESFMA/config.json` に保存されます。
- リンクしたデータは `<USB>/ESFMA/<アプリ名>/<元のパス>` に置かれます。マウントしたデータは `ESFMA <アプリ名>`（複数フォルダなら `ESFMA <アプリ名> <フォルダ>`）という APFS ボリュームに置かれます。
- `README.md` と `docs/` の翻訳は、一般のユーザー向けの簡単な説明です。
