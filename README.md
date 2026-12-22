# LuxKey – bộ gõ tiếng Việt cho macOS

Giao diện theo UniKey bản Windows (hộp Điều khiển: Bảng mã, Kiểu gõ, Phím chuyển; nút Kết thúc/Mở rộng/Hướng dẫn/Đóng; biểu tượng V/E; công cụ chuyển mã; gõ tắt).
Lõi xử lý là mã nguồn mở UniKey (`ukengine/`, tác giả Phạm Kim Long, GPL-2.0-or-later).

- Kiểu gõ: Telex, VNI, VIQR, Telex đơn giản. Bảng mã: Unicode, Unicode tổ hợp, TCVN3, VNI Windows, VIQR, VPS, VISCII, BK HCM 1/2, Vietware-F/X.
- Phím chuyển V/E: Ctrl+Shift hoặc Option+Z. Bấm biểu tượng trên thanh menu để đổi, bấm phải để mở menu (đổi nhanh bảng mã, kiểu gõ, mở bảng điều khiển, công cụ chuyển mã, cấp quyền Trợ năng, giới thiệu).
- Gõ tắt: sửa bảng gõ tắt trong TextEdit (hoặc ứng dụng văn bản khác) rồi quay lại LuxKey — bảng gõ tắt được nạp lại tự động. Tùy chọn "Gõ tắt cả khi tắt tiếng Việt" cho phép gõ tắt trong chế độ tiếng Anh mà không bỏ dấu.
- Cần cấp quyền **Trợ năng** (và Giám sát đầu vào nếu macOS hỏi) tại Cài đặt Hệ thống → Quyền riêng tư & Bảo mật. Có thể mở nhanh trang này từ menu chuột phải của biểu tượng LuxKey.

## Build
    scripts/test.sh        # kiểm thử lõi (Linux/macOS)
    scripts/build_mac.sh   # trên macOS: dist/LuxKey.app, .pkg, .dmg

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

Rồi đẩy tag: `git tag v1.0.0 && git push --tags`. Workflow sẽ build, ký, công chứng, đóng dấu và đăng `.pkg`/`.dmg` lên mục Releases.

Chưa có secret thì bản build chỉ ký tạm: lần đầu phải bấm chuột phải → Mở (hoặc Cài đặt Hệ thống → Quyền riêng tư & Bảo mật → Vẫn mở).

## Giấy phép
GPL-2.0-or-later (kế thừa UniKey). Mã lõi `ukengine/` © Phạm Kim Long.
