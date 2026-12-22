// SPDX-License-Identifier: GPL-2.0-or-later
#include "LuxCore.h"
#include "unikey.h"
#include "vnconv.h"
#include <algorithm>
#include <cstring>
#include <vector>

namespace lux {
namespace {

const int kIds[] = {CONV_CHARSET_XUTF8, CONV_CHARSET_UNIDECOMPOSED, CONV_CHARSET_TCVN3,
                    CONV_CHARSET_VNIWIN, CONV_CHARSET_VIQR, CONV_CHARSET_VPS,
                    CONV_CHARSET_VISCII, CONV_CHARSET_BKHCM1, CONV_CHARSET_BKHCM2,
                    CONV_CHARSET_VIETWAREF, CONV_CHARSET_VIETWAREX};

// Windows-1252, vùng 0x80..0x9F (ô trống giữ nguyên mã byte).
const char16_t kCp1252[32] = {
    0x20AC, 0x81,   0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021,
    0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x8D,   0x017D, 0x8F,
    0x90,   0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014,
    0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x9D,   0x017E, 0x0178};

char16_t cp1252ToUni(unsigned char b) { return (b >= 0x80 && b <= 0x9F) ? kCp1252[b - 0x80] : b; }

int uniToCp1252(char16_t c) {
    for (int i = 0; i < 32; i++)
        if (kCp1252[i] == c) return 0x80 + i;
    return c <= 0xFF ? c : -1;
}

std::u16string decode(const unsigned char *p, int n, Charset c) {
    std::u16string s;
    if (c == Charset::Unicode) return fromUtf8(std::string((const char *)p, n));
    if (c == Charset::UnicodeComposite) {
        for (int i = 0; i + 1 < n; i += 2) s += char16_t(p[i] | (p[i + 1] << 8));
        return s;
    }
    for (int i = 0; i < n; i++) s += cp1252ToUni(p[i]);
    return s;
}

} // namespace

const char *charsetName(Charset c) {
    static const char *n[] = {"Unicode", "Unicode tổ hợp", "TCVN3 (ABC)", "VNI Windows", "VIQR",
                              "VPS", "VISCII", "BK HCM 1", "BK HCM 2", "Vietware-F", "Vietware-X"};
    return n[(int)c];
}

const char *methodName(Method m) {
    static const char *n[] = {"Telex", "VNI", "VIQR", "Telex đơn giản"};
    return n[(int)m];
}

std::u16string fromUtf8(const std::string &s) {
    std::u16string out;
    for (size_t i = 0; i < s.size();) {
        unsigned char b = s[i++];
        int extra = b >= 0xF0 ? 3 : b >= 0xE0 ? 2 : b >= 0xC0 ? 1 : 0;
        char32_t cp = extra ? (b & (0x3F >> extra)) : b;
        while (extra-- && i < s.size()) cp = (cp << 6) | (s[i++] & 0x3F);
        if (cp > 0xFFFF) {
            cp -= 0x10000;
            out += char16_t(0xD800 + (cp >> 10));
            out += char16_t(0xDC00 + (cp & 0x3FF));
        } else
            out += char16_t(cp);
    }
    return out;
}

std::string toUtf8(const std::u16string &s) {
    std::string out;
    for (size_t i = 0; i < s.size(); i++) {
        char32_t c = s[i];
        if (c >= 0xD800 && c < 0xDC00 && i + 1 < s.size())
            c = 0x10000 + ((c - 0xD800) << 10) + (s[++i] - 0xDC00);
        if (c < 0x80) out += char(c);
        else if (c < 0x800) { out += char(0xC0 | (c >> 6)); out += char(0x80 | (c & 63)); }
        else if (c < 0x10000) {
            out += char(0xE0 | (c >> 12)); out += char(0x80 | ((c >> 6) & 63)); out += char(0x80 | (c & 63));
        } else {
            out += char(0xF0 | (c >> 18)); out += char(0x80 | ((c >> 12) & 63));
            out += char(0x80 | ((c >> 6) & 63)); out += char(0x80 | (c & 63));
        }
    }
    return out;
}

// ukengine dùng trạng thái toàn cục nên mỗi tiến trình chỉ có một Engine.
Engine::Engine() {
    UnikeySetup();
    configure(method_, charset_, opt_);
}

Engine::~Engine() { UnikeyCleanup(); }

void Engine::configure(Method m, Charset c, const Options &o) {
    method_ = m;
    charset_ = c;
    opt_ = o;
    UnikeyOptions u;
    std::memset(&u, 0, sizeof u);
    u.freeMarking = o.freeMarking;
    u.modernStyle = o.modernStyle;
    u.spellCheckEnabled = o.spellCheck;
    u.autoNonVnRestore = o.spellCheck && o.autoRestore;
    u.macroEnabled = o.macroEnabled;
    u.alwaysMacro = o.macroInEnglish;
    UnikeySetOptions(&u);
    static const UkInputMethod im[] = {UkTelex, UkVni, UkViqr, UkSimpleTelex};
    UnikeySetInputMethod(im[(int)m]);
    UnikeySetOutputCharset(kIds[(int)c]);
    UnikeySetVietKey(viet_ ? 1 : 0);
    reset();
}

void Engine::setVietnamese(bool on) {
    viet_ = on;
    UnikeySetVietKey(on ? 1 : 0);
    reset();
}

bool Engine::macroOnly() const {
    return !viet_ && opt_.macroEnabled && opt_.macroInEnglish;
}

void Engine::reset() { UnikeyResetBuf(); }

Result Engine::collect(bool isBreak) {
    Result r;
    r.backspaces = UnikeyBackspaces;
    if (UnikeyBufChars > 0)
        r.text = UnikeyOutput == UkKeyOutput ? decode(UnikeyBuf, UnikeyBufChars, Charset::VIQR)
                                             : decode(UnikeyBuf, UnikeyBufChars, charset_);
    r.handled = r.backspaces > 0 || !r.text.empty();
    (void)isBreak;
    return r;
}

Result Engine::key(char32_t ch, bool shift, bool capsLock) {
    // Chỉ ASCII mới tham gia ghép chữ; ký tự khác ngắt từ.
    if ((!viet_ && !macroOnly()) || ch > 126 || (ch < 32 && ch != 9 && ch != 13)) {
        reset();
        return Result();
    }
    bool isBreak = ch == 9 || ch == 13;
    UnikeySetCapsState(shift, capsLock);
    UnikeyFilter((unsigned)ch);
    Result r = collect(isBreak);
    if (isBreak) {
        // Bỏ ký tự Enter/Tab trong chuỗi ra, phím gốc sẽ được gửi lại.
        if (r.handled) {
            if (!r.text.empty() && r.text.back() == char16_t(ch)) r.text.pop_back();
            r.passKey = true;
        }
        reset();
    }
    return r;
}

Result Engine::backspace() {
    Result r;
    if (!viet_ && !macroOnly()) return r;
    UnikeyBackspacePress();
    r = collect(false);
    // Chỉ xóa đúng một đơn vị và không viết lại gì: để phím gốc tự làm.
    if (r.backspaces <= 1 && r.text.empty()) return Result();
    return r;
}

bool Engine::loadMacros(const std::string &path) { return UnikeyLoadMacroTable(path.c_str()) != 0; }

bool convert(const std::u16string &in, Charset from, Charset to, std::u16string &out) {
    std::string src;
    if (from == Charset::Unicode || from == Charset::UnicodeComposite) {
        src = toUtf8(in);
    } else {
        for (char16_t c : in) {
            int b = uniToCp1252(c);
            src += b < 0 ? '?' : char(b);
        }
    }
    int inId = (from == Charset::Unicode || from == Charset::UnicodeComposite) ? CONV_CHARSET_UNIUTF8 : kIds[(int)from];
    int outId = to == Charset::Unicode ? CONV_CHARSET_UNIUTF8 : kIds[(int)to];
    out.clear();
    if (src.empty()) return true;
    std::vector<unsigned char> buf(src.size() * 8 + 64);
    int inLen = (int)src.size(), outLen = (int)buf.size();
    if (VnConvert(inId, outId, (UKBYTE *)&src[0], buf.data(), &inLen, &outLen) != 0) return false;
    out = decode(buf.data(), outLen, to);
    return true;
}

} // namespace lux
