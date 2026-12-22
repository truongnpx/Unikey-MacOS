
## Chạy chính thống trên macOS (không bị cảnh báo)
macOS chỉ coi một app là "chính thống" khi nó được **ký Developer ID** và **công chứng (notarize)** bởi Apple. Việc này cần tài khoản Apple Developer Program (99 USD/năm). Khi đã có, thêm các secret sau vào repo (Settings → Secrets and variables → Actions):

| Secret | Nội dung |
|---|---|
| `MACOS_CERT_P12` | chứng chỉ "Developer ID Application" và "Developer ID Installer" xuất ra .p12, mã hóa base64 |
| `MACOS_CERT_PASSWORD` | mật khẩu file .p12 |
| `MACOS_SIGN_ID` | ví dụ `Developer ID Application: Tên Bạn (TEAMID)` |
| `MACOS_INSTALLER_ID` | ví dụ `Developer ID Installer: Tên Bạn (TEAMID)` |
| `APPLE_ID`, `APPLE_TEAM_ID` | Apple ID và Team ID |
| `APPLE_APP_PASSWORD` | mật khẩu riêng cho ứng dụng (appleid.apple.com) |

Rồi đẩy tag `git tag v1.0.0 && git push --tags`: workflow sẽ build, ký, công chứng, đóng dấu và đăng `.pkg`/`.dmg` lên mục Releases.

Chưa có các secret trên thì bản build vẫn chạy nhưng chỉ ký tạm: lần đầu phải bấm chuột phải → Mở (hoặc Cài đặt Hệ thống → Quyền riêng tư & Bảo mật → Vẫn mở).

## Giấy phép
GPL-2.0-or-later (kế thừa UniKey). Mã lõi `ukengine/` © Phạm Kim Long.
