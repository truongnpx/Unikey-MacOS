// SPDX-License-Identifier: GPL-2.0-or-later
// Kiểm thử lõi: mô phỏng một ô nhập văn bản nhận phím, xóa lùi và chuỗi ra.
#include "../core/LuxCore.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

using namespace lux;
static Engine *E;
static int fails = 0, total = 0;

static std::string type(const std::string &keys) {
    E->reset();
    std::u16string screen;
    for (char k : keys) {
        if (k == '\b') {
            Result r = E->backspace();
            if (!r.handled) { if (!screen.empty()) screen.pop_back(); }
            else { screen.resize(screen.size() - std::min<size_t>(screen.size(), r.backspaces)); screen += r.text; }
            continue;
        }
        Result r = E->key((unsigned char)k, k >= 'A' && k <= 'Z', false);
        if (r.handled) {
            screen.resize(screen.size() - std::min<size_t>(screen.size(), r.backspaces));
            screen += r.text;
            if (r.passKey) screen += char16_t(k);
        } else screen += char16_t((unsigned char)k);
    }
    return toUtf8(screen);
}

static void check(const std::string &keys, const std::string &want) {
    total++;
    std::string got = type(keys);
    if (got != want) {
        fails++;
        printf("FAIL  [%s] -> [%s], mong đợi [%s]\n", keys.c_str(), got.c_str(), want.c_str());
    }
}

int main() {
    Engine engine;
    E = &engine;
    Options o;
    engine.configure(Method::Telex, Charset::Unicode, o);
    check("tieengs Vieetj", "tiếng Việt");
    check("Coongj hoaf xax hooij chur nghiax", "Cộng hòa xã hội chủ nghĩa");
    check("dd DD Dd", "đ Đ Đ");
    check("truwowngf", "trường");
    check("nguowif", "người");
    check("quyeens", "quyến");
    check("giaf", "già");
    check("thuyr", "thủy");
    check("asz", "a");
    check("ass", "as");
    check("aaa", "aa");
    check("VIEETJ NAM", "VIỆT NAM");
    check("tieesng", "tiếng");
    check("toans\b", "tóa");
    check("hoaf\b", "hò");
    check("vieet\b\b", "vi");
    check("window ", "window ");
    check("expect ", "expect ");
    check("google ", "google ");
    check("chaof\r", "chào\r");
    check("xin,chaof.", "xin,chào.");
    check("hello123", "hello123");

    o.modernStyle = true;
    engine.configure(Method::Telex, Charset::Unicode, o);
    check("hoaf thuyr", "hoà thuỷ");
    o.modernStyle = false;

    o.spellCheck = false;
    engine.configure(Method::Telex, Charset::Unicode, o);
    check("GDDT", "GĐT");
    o.spellCheck = true;

    engine.configure(Method::VNI, Charset::Unicode, o);
    check("tie61ng Vie65t", "tiếng Việt");
    check("d9u7o72ng", "đường");
    engine.configure(Method::VIQR, Charset::Unicode, o);
    check("tie^'ng Vie^.t", "tiếng Việt");
    engine.configure(Method::SimpleTelex, Charset::Unicode, o);
    check("w tuw", "w tư");

    engine.configure(Method::Telex, Charset::UnicodeComposite, o);
    check("Vieetj", "Vi\xC3\xAA\xCC\xA3t");
    engine.configure(Method::Telex, Charset::VNIWin, o);
    check("as", "a\xC3\xB9");          // a + 0xF9 = "aù"
    check("ass", "as");
    check("as\b", "");
    engine.configure(Method::Telex, Charset::TCVN3, o);
    check("as", "\xC2\xB8");           // á = 0xB8
    engine.configure(Method::Telex, Charset::VIQR, o);
    check("tieengs", "tie^'ng");

    engine.configure(Method::Telex, Charset::Unicode, o);
    engine.setVietnamese(false);
    check("tieengs", "tieengs");
    engine.setVietnamese(true);

    // Gõ tắt
    const char *path = "/tmp/luxkey_macro_test.txt";
    FILE *f = fopen(path, "wb");
    fputs("\xEF\xBB\xBF;DO NOT DELETE THIS LINE*** version=1 ***\nvn:Việt Nam\nko:không\n", f);
    fclose(f);
    total++;
    if (!engine.loadMacros(path)) { fails++; puts("FAIL  không nạp được bảng gõ tắt"); }
    o.macroEnabled = true;
    engine.configure(Method::Telex, Charset::Unicode, o);
    check("vn ", "việt nam ");
    check("VN ", "VIỆT NAM ");
    check("ko\r", "không\r");
    check("ko.", "không.");
    o.macroEnabled = false;
    engine.configure(Method::Telex, Charset::Unicode, o);
    check("vn ", "vn ");

    // Gõ tắt cả khi đang tắt tiếng Việt: không bỏ dấu, nhưng vẫn mở gõ tắt.
    o.macroEnabled = true;
    o.macroInEnglish = true;
    engine.configure(Method::Telex, Charset::Unicode, o);
    engine.setVietnamese(false);
    check("vn ", "việt nam ");
    check("VN ", "VIỆT NAM ");
    check("as ", "as ");
    check("tieengs ", "tieengs ");
    check("ko.", "không.");
    engine.setVietnamese(true);
    o.macroInEnglish = false;
    o.macroEnabled = false;
    engine.configure(Method::Telex, Charset::Unicode, o);

    // Chuyển mã khứ hồi
    const std::u16string s = u"Đường đến ngày Độc lập, tiếng Việt: ắằẳẵặ ỰỮỬ";
    for (int c = 0; c < (int)Charset::Count; c++) {
        std::u16string enc, dec;
        total++;
        bool ok = convert(s, Charset::Unicode, (Charset)c, enc) && convert(enc, (Charset)c, Charset::Unicode, dec);
        // Các bảng mã 1 byte (TCVN3, BK HCM 1...) không có đủ chữ hoa có dấu.
        bool single = c == 2 || c == 5 || c == 6 || c == 7 || c == 9;
        if (!ok || (!single && c != (int)Charset::UnicodeComposite && dec != s)) {
            fails++;
            printf("FAIL  chuyển mã khứ hồi %s -> [%s]\n", charsetName((Charset)c), toUtf8(dec).c_str());
        }
    }

    // Gõ dài liên tục không được tràn bộ đệm
    std::string longKeys;
    for (int i = 0; i < 2000; i++) longKeys += "tieengs";
    total++;
    engine.configure(Method::Telex, Charset::Unicode, o);
    type(longKeys);
    srand(7);
    const char *alpha = "abcdeghiklmnopqrstuvxyzw aeodsfrxj123.,\b\r";
    for (int m = 0; m < (int)Method::Count; m++)
        for (int c = 0; c < (int)Charset::Count; c++) {
            engine.configure((Method)m, (Charset)c, o);
            std::string k;
            for (int i = 0; i < 20000; i++) k += alpha[rand() % strlen(alpha)];
            type(k);
        }

    printf("%d/%d ca đạt\n", total - fails, total);
    return fails ? 1 : 0;
}
