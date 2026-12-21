# ESFMA — Mac 앱 외부 저장소

**앱의 데이터를 USB 드라이브로 옮기세요. 앱은 계속 사용할 수 있습니다. 앱 자체는 Mac에 남습니다.**

[English](../README.md) · [简体中文](README.zh-Hans.md) · [日本語](README.ja.md) · 한국어 · [हिन्दी](README.hi.md) · [Deutsch](README.de.md) · [Русский](README.ru.md)

<a href="../../releases/latest"><img src="https://img.shields.io/badge/Download-macOS-2f81f7?style=for-the-badge&logo=apple&logoColor=white" alt="macOS용 다운로드"></a>

macOS 13 이상. 무료. APFS 형식 USB 드라이브에서 가장 잘 동작합니다.

![ESFMA 기본 창](screenshots/app-ko.png)

## 기능

- Mac의 모든 앱과 각 앱이 데이터를 저장하는 위치를 보여 줍니다.
- 선택한 데이터 폴더를 USB 드라이브로 옮깁니다.
- 옮기는 방법이 두 가지 있습니다: **Transfer to USB**(링크)와 **Mount on USB**(APFS 볼륨).
- 그 앱에 가장 좋은 버튼에 **(Recommended)** 표시가 붙습니다.
- **Bring back to Mac**은 데이터를 Mac으로 되돌리고 USB 복사본을 지웁니다.
- **Move app to USB**는 앱 자체를 USB 드라이브로 옮깁니다.
- **Re-sign App**은 Mac 앱의 App Store 샌드박스를 없앱니다.
- 처음 실행할 때 짧은 안내를 보여 줍니다. **How it works** 버튼으로 다시 열 수 있습니다.

## 사용 방법

1. USB 드라이브를 연결하고 옮길 앱을 종료합니다.
2. 왼쪽 목록에서 앱을 고릅니다.
3. 폴더 목록에서 옮길 폴더를 선택합니다. 아무것도 선택하지 않으면 Mac에 있는 모든 로컬 폴더를 사용합니다.
4. **(Recommended)** 라고 표시된 버튼을 누릅니다.

![ESFMA 사용 안내](screenshots/how-it-works-ko.png)

## Transfer와 Mount 중 무엇을 쓰나요?

| | Transfer to USB | Mount on USB |
| --- | --- | --- |
| 하는 일 | 폴더를 USB 드라이브로 복사하고 원래 자리에 링크를 남깁니다. | 폴더마다 USB 드라이브에 새 APFS 볼륨을 만들고 원래 폴더 경로에 마운트합니다. |
| 잘 맞는 앱 | 일반 Mac 앱. | 샌드박스 앱: App Store 앱과 PlayCover 게임. |
| USB 드라이브 형식 | 아무 형식이나 가능. | APFS만 가능. |
| USB 드라이브를 뺄 때 | 앱이 그 폴더를 찾지 못합니다. | 먼저 추출하세요. 데이터가 손상될 수 있습니다. |

링크는 샌드박스 앱의 컨테이너 밖을 가리키므로 macOS가 쓰기와 삭제를 막습니다. 마운트한 볼륨은 같은 경로에 있으므로 샌드박스가 허용합니다.

## 알아 두기

- 데이터를 옮기기 전에 앱을 종료하세요.
- 앱이 데이터를 쓰는 동안 USB 드라이브를 꽂아 두세요. 뽑기 전에 추출하세요.
- 게임이 열리지만 데이터를 읽거나 지우는 중 오류가 나오면 **Mount on USB**를 사용하세요.
- 일부 폴더는 전체 디스크 접근 권한이 필요합니다. ESFMA가 앱 데이터를 읽지 못하면 시스템 설정 → 개인 정보 보호 및 보안 → 전체 디스크 접근 권한에서 ESFMA를 켜세요.
- 이 앱은 로컬 서명(임시 서명, 공증 없음)입니다. 처음 열 때 앱을 오른쪽 클릭하고 **열기**를 고르거나, 시스템 설정 → 개인 정보 보호 및 보안에서 허용하세요.

## 다운로드

최신 버전은 **[Releases](../../releases/latest)** 에서 받으세요.

1. 최신 릴리스에서 `ESFMA-macOS.zip`을 다운로드합니다.
2. 압축을 풉니다.
3. `ESFMA.app`을 응용 프로그램 폴더로 옮기고 엽니다.

버전 태그(예: `v0.1.0`)를 푸시하면 GitHub Actions가 릴리스를 만듭니다.

## 소스에서 빌드

macOS 13 이상과 Xcode 명령 줄 도구(`xcode-select --install`)가 필요합니다.

```bash
git clone <저장소 주소>
cd <저장소 폴더>
scripts/build.sh
open dist/ESFMA.app
```

성공하면 `Built .../dist/ESFMA.app`이 출력됩니다. 빌드가 실패해도 작동하는 앱은 바뀌지 않습니다.

## 개발자 참고

- Objective-C와 AppKit으로 작성했습니다. 외부 라이브러리는 없습니다.
- 설정은 `~/Library/Application Support/ESFMA/config.json`에 저장됩니다.
- 링크한 데이터는 `<USB>/ESFMA/<앱 이름>/<원래 경로>`에 들어갑니다. 마운트한 데이터는 `ESFMA <앱 이름>`(폴더가 여러 개면 `ESFMA <앱 이름> <폴더>`) APFS 볼륨에 들어갑니다.
- `README.md`와 `docs/`의 번역은 일반 사용자를 위한 간단한 안내입니다.
