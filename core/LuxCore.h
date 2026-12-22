// SPDX-License-Identifier: GPL-2.0-or-later
// Lớp bọc độc lập nền tảng quanh UniKey ukengine.
#pragma once
#include <string>

namespace lux {

// Thứ tự khớp với danh sách trong hộp chọn của giao diện.
enum class Charset { Unicode, UnicodeComposite, TCVN3, VNIWin, VIQR, VPS, VISCII, BKHCM1, BKHCM2, VietwareF, VietwareX, Count };
enum class Method { Telex, VNI, VIQR, SimpleTelex, Count };

const char *charsetName(Charset c);
const char *methodName(Method m);

struct Options {
    bool freeMarking = true;     // cho phép gõ tự do
    bool modernStyle = false;    // oà, uý thay vì òa, úy
    bool spellCheck = true;
    bool autoRestore = true;     // khôi phục phím với từ sai
    bool macroEnabled = false;
    bool macroInEnglish = false; // gõ tắt cả khi tắt tiếng Việt
};

struct Result {
    bool handled = false;    // false: cứ để phím gốc đi qua
    int backspaces = 0;      // số lần xóa lùi cần gửi
    std::u16string text;     // chuỗi cần gửi sau khi xóa
    bool passKey = false;    // (Enter/Tab) gửi lại phím gốc sau text
};

class Engine {
public:
    Engine();
    ~Engine();
    void configure(Method m, Charset c, const Options &o);
    void setVietnamese(bool on);
    bool vietnamese() const { return viet_; }
    // ch: ký tự mà bàn phím sinh ra (đã tính Shift/CapsLock).
    Result key(char32_t ch, bool shift, bool capsLock);
    Result backspace();
    void reset();
    bool loadMacros(const std::string &path);

private:
    Result collect(bool isBreak);
    bool macroOnly() const; // tắt tiếng Việt nhưng vẫn chạy gõ tắt
    Method method_ = Method::Telex;
    Charset charset_ = Charset::Unicode;
    Options opt_;
    bool viet_ = true;
};

// Công cụ chuyển mã. Chuỗi vào/ra là Unicode (mã cũ biểu diễn theo Windows-1252).
// Đầu vào Unicode phải ở dạng dựng sẵn (NFC).
bool convert(const std::u16string &in, Charset from, Charset to, std::u16string &out);

std::u16string fromUtf8(const std::string &s);
std::string toUtf8(const std::u16string &s);

} // namespace lux
