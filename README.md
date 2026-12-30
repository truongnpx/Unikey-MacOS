# LuxKey – bộ gõ tiếng Việt cho macOS

Bộ gõ tiếng Việt cho macOS dựa trên mã nguồn mở **UniKey**, giao diện hiện đại, nằm trên thanh menu.
Lõi xử lý là `ukengine/` (tác giả Phạm Kim Long, GPL-2.0-or-later).

- **Kiểu gõ:** Telex, VNI, VIQR, Telex đơn giản.
- **Bảng mã:** Unicode, Unicode tổ hợp, TCVN3, VNI Windows, VIQR, VPS, VISCII, BK HCM 1/2, Vietware-F/X.
- **Chuyển Việt/Anh:** Ctrl+Shift hoặc Option+Z, hoặc bấm biểu tượng V/E trên thanh menu (menu nhanh có đổi kiểu gõ, bảng mã, gõ tắt).
- **Gõ tắt:** sửa bảng gõ tắt bằng TextEdit rồi quay lại LuxKey, bảng tự được nạp lại. Có tùy chọn gõ tắt cả khi tắt tiếng Việt.
- **Công cụ chuyển mã** văn bản trong clipboard giữa các bảng mã.

## Cài đặt

Yêu cầu macOS 11 trở lên (Intel hoặc Apple Silicon).

### Cách 1: một lệnh (nhanh nhất)
Mở **Terminal** (Spotlight → gõ "Terminal") rồi dán:

    curl -fsSL https://raw.githubusercontent.com/truongnpx/Unikey-MacOS/main/install.sh | bash

Script tự tải bản mới nhất, cài vào Applications, mở LuxKey. Gỡ cài đặt: thêm `-s -- --uninstall` sau chữ `bash`.

### Cách 2: tải file thủ công
1. Vào [Releases](https://github.com/truongnpx/Unikey-MacOS/releases/latest), tải `LuxKey-….dmg`.
2. Mở file `.dmg`, kéo **LuxKey** vào **Applications**.
3. Mở LuxKey. Nếu macOS báo *"LuxKey chưa được mở / không thể xác minh"* (do app chưa công chứng Apple), chọn một trong hai:
   - **Cài đặt Hệ thống → Quyền riêng tư & Bảo mật**, kéo xuống phần Bảo mật, bấm **Vẫn mở (Open Anyway)**, nhập mật khẩu.
   - Hoặc chạy trong Terminal: `xattr -cr /Applications/LuxKey.app` rồi mở lại app.

### Cấp quyền lần đầu
Lần đầu mở, LuxKey hiện cửa sổ hướng dẫn. Hãy bật LuxKey ở **hai** mục trong Cài đặt Hệ thống → Quyền riêng tư & Bảo mật:
- **Trợ năng**
- **Giám sát đầu vào**

Cửa sổ tự cập nhật khi bạn cấp xong. Biểu tượng trên thanh menu là chữ **V đỏ** (tiếng Việt) hoặc **E xanh** (English); dấu **!** xám nghĩa là chưa có quyền. Thử gõ `vieetj` trong Ghi chú, kết quả đúng là "việt".

### Gặp sự cố?
| Triệu chứng | Cách xử lý |
|---|---|
| Không thấy cửa sổ LuxKey | App nằm trên thanh menu, không có biểu tượng ở Dock. Bấm biểu tượng V/E → Bảng điều khiển. |
| Đã bật quyền mà vẫn không gõ được tiếng Việt | Sau khi cài bản mới, quyền cũ có thể mất hiệu lực. Bấm **Đặt lại quyền** trong cửa sổ hướng dẫn, hoặc xóa LuxKey khỏi hai mục quyền (dấu −) rồi mở lại app và cấp lại. |
| Gõ ra chữ thường, không có dấu | Kiểm tra biểu tượng đang là **V** (không phải E) và kiểu gõ là Telex. |
| Muốn khởi động cùng máy | Bảng điều khiển → bật "Khởi động cùng macOS". |

## Nhật ký sửa lỗi gõ
- Sửa engine từ chối nhầm các vần `oao` (ngoáo, khoào), `oem` (ngoẻm) và `oeng` (xoẻng, loẻng): giờ gõ bình thường.
- Gửi Unicode chỉ gắn vào sự kiện key-down, từng ký tự một qua `CGEventTapPostEvent`, tránh hỏng ký tự khi gõ nhanh.
- Thêm bộ test gõ từng phím `tests/words.tsv` (4016 ca Telex/VNI: đặt dấu, đổi dấu, xóa dấu `z`, xóa lùi rồi gõ lại), chạy cùng ASan trong `scripts/test.sh` và CI.
- Kiểu đặt dấu `hòa`/`hoà` là hai quy ước, chỉnh bằng "Đặt dấu kiểu mới".
- Còn lỗi? Mở Issue kèm từ gõ sai, kết quả hiện ra, ứng dụng đang gõ và tốc độ gõ.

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
