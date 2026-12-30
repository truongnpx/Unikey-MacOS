// SPDX-License-Identifier: GPL-2.0-or-later
// Gõ từng phím từng từ trong tests/words.tsv (mode<TAB>phím<TAB>kết quả mong đợi) và so sánh.
// Phím '\b' = Delete. mode: T=Telex, V=VNI. Kiểu đặt dấu cũ (hòa), bật kiểm tra chính tả.
#include "../core/LuxCore.h"
#include <cstdio>
#include <fstream>
#include <string>
using namespace lux;
int main(int argc, char **argv) {
    std::ifstream in(argc > 1 ? argv[1] : "tests/words.tsv");
    if (!in) { puts("Không mở được words.tsv"); return 2; }
    Engine e; Options o; o.spellCheck = true; o.modernStyle = false;
    std::string line; long total = 0, fail = 0;
    while (std::getline(in, line)) {
        size_t a = line.find('\t'), b = line.find('\t', a + 1);
        if (a == std::string::npos || b == std::string::npos) continue;
        std::string keys = line.substr(a + 1, b - a - 1), want = line.substr(b + 1);
        e.configure(line[0] == 'T' ? Method::Telex : Method::VNI, Charset::Unicode, o);
        std::u16string scr;
        for (char k : keys) {
            Result r = (k == '\b') ? e.backspace() : e.key((unsigned char)k, k >= 'A' && k <= 'Z', false);
            if (k == '\b' && !r.handled) { if (!scr.empty()) scr.pop_back(); continue; }
            if (r.handled) {
                scr.resize(scr.size() - std::min<size_t>(scr.size(), r.backspaces));
                scr += r.text;
                if (r.passKey) scr += char16_t(k);
            } else scr += char16_t((unsigned char)k);
        }
        total++;
        if (toUtf8(scr) != want) { if (++fail <= 20) printf("FAIL [%s] -> [%s], mong đợi [%s]\n", keys.c_str(), toUtf8(scr).c_str(), want.c_str()); }
    }
    printf("words: %ld/%ld ca đạt\n", total - fail, total);
    return fail ? 1 : 0;
}
