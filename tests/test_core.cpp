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

// Kiểm tra âm tiết gốc và đủ 5 thanh: sắc, huyền, hỏi, ngã, nặng.
static void checkToneSeries(const char *baseKeys, const char *baseWant,
                            const char *sac, const char *huyen, const char *hoi,
                            const char *nga, const char *nang) {
    check(baseKeys, baseWant);
    static const char *toneKeys[] = {"s", "f", "r", "x", "j"};
    const char *toned[] = {sac, huyen, hoi, nga, nang};
    for (int i = 0; i < 5; i++) check(std::string(baseKeys) + toneKeys[i], toned[i]);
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

    // Kiểm thử diện rộng: đủ 12 nguyên âm × 6 thanh, 27 phụ âm đầu, 8 phụ âm cuối
    // và các cụm nguyên âm khó (iê, uô, ươ, uy, uyê, uyu, yê, oai, oay, oeo...).
    struct VowelCase {
        const char *keys, *plain, *coda;
        const char *tones[5];
    };
    static const VowelCase vowelCases[] = {
        {"a",  "a",  "",  {"á", "à", "ả", "ã", "ạ"}},
        {"aw", "ă",  "n", {"ắ", "ằ", "ẳ", "ẵ", "ặ"}},
        {"aa", "â",  "n", {"ấ", "ầ", "ẩ", "ẫ", "ậ"}},
        {"e",  "e",  "",  {"é", "è", "ẻ", "ẽ", "ẹ"}},
        {"ee", "ê",  "",  {"ế", "ề", "ể", "ễ", "ệ"}},
        {"i",  "i",  "",  {"í", "ì", "ỉ", "ĩ", "ị"}},
        {"o",  "o",  "",  {"ó", "ò", "ỏ", "õ", "ọ"}},
        {"oo", "ô",  "",  {"ố", "ồ", "ổ", "ỗ", "ộ"}},
        {"ow", "ơ",  "",  {"ớ", "ờ", "ở", "ỡ", "ợ"}},
        {"u",  "u",  "",  {"ú", "ù", "ủ", "ũ", "ụ"}},
        {"uw", "ư",  "",  {"ứ", "ừ", "ử", "ữ", "ự"}},
        {"y",  "y",  "",  {"ý", "ỳ", "ỷ", "ỹ", "ỵ"}},
    };
    static const char *toneKeys[] = {"s", "f", "r", "x", "j"};
    for (const auto &v : vowelCases) {
        check(std::string("b") + v.keys + v.coda, std::string("b") + v.plain + v.coda);
        for (int i = 0; i < 5; i++)
            check(std::string("b") + v.keys + v.coda + toneKeys[i],
                  std::string("b") + v.tones[i] + v.coda);
    }

    struct SeriesCase {
        const char *baseKeys, *baseWant, *sac, *huyen, *hoi, *nga, *nang;
    };
    static const SeriesCase seriesCases[] = {
        {"bai",      "bai",      "bái",      "bài",      "bải",      "bãi",      "bại"},
        {"bao",      "bao",      "báo",      "bào",      "bảo",      "bão",      "bạo"},
        {"bau",      "bau",      "báu",      "bàu",      "bảu",      "bãu",      "bạu"},
        {"bay",      "bay",      "báy",      "bày",      "bảy",      "bãy",      "bạy"},
        {"caau",     "câu",      "cấu",      "cầu",      "cẩu",      "cẫu",      "cậu"},
        {"caay",     "cây",      "cấy",      "cầy",      "cẩy",      "cẫy",      "cậy"},
        {"beo",      "beo",      "béo",      "bèo",      "bẻo",      "bẽo",      "bẹo"},
        {"keeu",     "kêu",      "kếu",      "kều",      "kểu",      "kễu",      "kệu"},
        {"bia",      "bia",      "bía",      "bìa",      "bỉa",      "bĩa",      "bịa"},
        {"kieem",    "kiêm",     "kiếm",     "kiềm",     "kiểm",     "kiễm",     "kiệm"},
        {"kieen",    "kiên",     "kiến",     "kiền",     "kiển",     "kiễn",     "kiện"},
        {"bieeu",    "biêu",     "biếu",     "biều",     "biểu",     "biễu",     "biệu"},
        {"chieeu",   "chiêu",    "chiếu",    "chiều",    "chiểu",    "chiễu",    "chiệu"},
        {"nhieeu",   "nhiêu",    "nhiếu",    "nhiều",    "nhiểu",    "nhiễu",    "nhiệu"},
        {"tieeu",    "tiêu",     "tiếu",     "tiều",     "tiểu",     "tiễu",     "tiệu"},
        {"trieeu",   "triêu",    "triếu",    "triều",    "triểu",    "triễu",    "triệu"},
        {"xiu",      "xiu",      "xíu",      "xìu",      "xỉu",      "xĩu",      "xịu"},
        {"hoa",      "hoa",      "hóa",      "hòa",      "hỏa",      "hõa",      "họa"},
        {"khoe",     "khoe",     "khóe",     "khòe",     "khỏe",     "khõe",     "khọe"},
        {"boi",      "boi",      "bói",      "bòi",      "bỏi",      "bõi",      "bọi"},
        {"ngoai",    "ngoai",    "ngoái",    "ngoài",    "ngoải",    "ngoãi",    "ngoại"},
        {"ngoay",    "ngoay",    "ngoáy",    "ngoày",    "ngoảy",    "ngoãy",    "ngoạy"},
        {"ngoeo",    "ngoeo",    "ngoéo",    "ngoèo",    "ngoẻo",    "ngoẽo",    "ngoẹo"},
        {"booi",     "bôi",      "bối",      "bồi",      "bổi",      "bỗi",      "bội"},
        {"bowi",     "bơi",      "bới",      "bời",      "bởi",      "bỡi",      "bợi"},
        {"mua",      "mua",      "múa",      "mùa",      "mủa",      "mũa",      "mụa"},
        {"quaan",    "quân",     "quấn",     "quần",     "quẩn",     "quẫn",     "quận"},
        {"huee",     "huê",      "huế",      "huề",      "huể",      "huễ",      "huệ"},
        {"quee",     "quê",      "quế",      "quề",      "quể",      "quễ",      "quệ"},
        {"tui",      "tui",      "túi",      "tùi",      "tủi",      "tũi",      "tụi"},
        {"muoon",    "muôn",     "muốn",     "muồn",     "muổn",     "muỗn",     "muộn"},
        {"tuooi",    "tuôi",     "tuối",     "tuồi",     "tuổi",     "tuỗi",     "tuội"},
        {"thuowng",  "thương",   "thướng",   "thường",   "thưởng",   "thưỡng",   "thượng"},
        {"thuow",    "thuơ",     "thuớ",     "thuờ",     "thuở",     "thuỡ",     "thuợ"},
        {"thuy",     "thuy",     "thúy",     "thùy",     "thủy",     "thũy",     "thụy"},
        {"quy",      "quy",      "quý",      "quỳ",      "quỷ",      "quỹ",      "quỵ"},
        {"chuyeen",  "chuyên",   "chuyến",   "chuyền",   "chuyển",   "chuyễn",   "chuyện"},
        {"quyeen",   "quyên",    "quyến",    "quyền",    "quyển",    "quyễn",    "quyện"},
        {"nguyeen",  "nguyên",   "nguyến",   "nguyền",   "nguyển",   "nguyễn",   "nguyện"},
        {"tuyeen",   "tuyên",    "tuyến",    "tuyền",    "tuyển",    "tuyễn",    "tuyện"},
        {"thuyeen",  "thuyên",   "thuyến",   "thuyền",   "thuyển",   "thuyễn",   "thuyện"},
        {"cuwa",     "cưa",      "cứa",      "cừa",      "cửa",      "cữa",      "cựa"},
        {"cuwu",     "cưu",      "cứu",      "cừu",      "cửu",      "cữu",      "cựu"},
        {"yeeu",     "yêu",      "yếu",      "yều",      "yểu",      "yễu",      "yệu"},
        {"khuaay",   "khuây",    "khuấy",    "khuầy",    "khuẩy",    "khuẫy",    "khuậy"},
        {"quaay",    "quây",     "quấy",     "quầy",     "quẩy",     "quẫy",     "quậy"},
        {"xoawn",    "xoăn",     "xoắn",     "xoằn",     "xoẳn",     "xoẵn",     "xoặn"},
        {"gia",      "gia",      "giá",      "già",      "giả",      "giã",      "giạ"},
        {"qua",      "qua",      "quá",      "quà",      "quả",      "quã",      "quạ"},
        {"yeen",     "yên",      "yến",      "yền",      "yển",      "yễn",      "yện"},
    };
    for (const auto &s : seriesCases)
        checkToneSeries(s.baseKeys, s.baseWant, s.sac, s.huyen, s.hoi, s.nga, s.nang);

    struct PairCase { const char *keys, *want; };
    static const PairCase consonantCases[] = {
        // 27 phụ âm đầu (b, c, ch, d, đ, g, gh, gi, h, k, kh, l, m, n, ng, ngh, nh,
        // p, ph, qu, r, s, t, th, tr, v, x)
        {"bas",   "bá"},   {"cas",   "cá"},   {"chas",  "chá"},  {"dams",  "dám"},
        {"ddas",  "đá"},   {"gas",   "gá"},   {"ghes",  "ghé"},  {"gias",  "giá"},
        {"has",   "há"},   {"kes",   "ké"},   {"khas",  "khá"},  {"las",   "lá"},
        {"mas",   "má"},   {"nas",   "ná"},   {"ngas",  "ngá"},  {"nghes", "nghé"},
        {"nhas",  "nhá"},  {"pas",   "pá"},   {"phas",  "phá"},  {"quas",  "quá"},
        {"ras",   "rá"},   {"sas",   "sá"},   {"tas",   "tá"},   {"thas",  "thá"},
        {"tras",  "trá"},  {"vas",   "vá"},   {"xas",   "xá"},
        // 8 phụ âm cuối (c, ch, m, n, ng, nh, p, t)
        {"bacs",  "bác"},  {"bachs", "bách"}, {"bams",  "bám"},  {"bans",  "bán"},
        {"bangs", "báng"}, {"banhs", "bánh"}, {"bawps", "bắp"},  {"bats",  "bát"},
    };
    for (const auto &p : consonantCases) check(p.keys, p.want);

    static const PairCase clusterCases[] = {
        {"bieecs",   "biếc"},    {"bieecj",   "biệc"},    {"bieets",   "biết"},
        {"bieetj",   "biệt"},    {"tieeps",   "tiếp"},    {"hieepj",   "hiệp"},
        {"tieengs",  "tiếng"},   {"mieengs",  "miếng"},   {"chieecs",  "chiếc"},
        {"thuoocs",  "thuốc"},   {"thuoocj",  "thuộc"},   {"dduowcj",  "được"},
        {"nuowcs",   "nước"},    {"luowts",   "lướt"},    {"cuowis",   "cưới"},
        {"muowif",   "mười"},    {"nguowif",  "người"},   {"ruowuj",   "rượu"},
        {"huowu",    "hươu"},    {"buowir",   "bưởi"},    {"suowir",   "sưởi"},
        {"tuowis",   "tưới"},    {"luowis",   "lưới"},    {"cuowif",   "cười"},
        {"tuowi",    "tươi"},    {"dduowngf", "đường"},   {"truowngf", "trường"},
        {"tuowngr",  "tưởng"},   {"duowngx",  "dưỡng"},   {"khuyur",   "khuỷu"},
        {"khuya",    "khuya"},   {"quynhf",   "quỳnh"},   {"khuynhf",  "khuỳnh"},
        {"quyts",    "quýt"},    {"duyeen",   "duyên"},   {"duyeejt",  "duyệt"},
        {"quyeetj",  "quyệt"},   {"tuyeetj",  "tuyệt"},   {"huyeejn",  "huyện"},
        {"luyeejn",  "luyện"},   {"khuyeen",  "khuyên"},  {"khuyeens", "khuyến"},
        {"khuyeenf", "khuyền"},  {"khuyeenr", "khuyển"},  {"guwir",    "gửi"},
        {"dduwa",    "đưa"},     {"dduwas",   "đứa"},     {"luwu",     "lưu"},
        {"huwux",    "hữu"},     {"hoawcj",   "hoặc"},    {"khoawngs", "khoắng"},
        {"khoanhr",  "khoảnh"},  {"gif",      "gì"},
    };
    for (const auto &p : clusterCases) check(p.keys, p.want);

    // Ví dụ người dùng báo lỗi, chữ hoa, dấu câu, khoảng trắng và xóa lùi.
    check("kieemr", "kiểm");
    check("Kieemr", "Kiểm");
    check("KIEEMR", "KIỂM");
    check("nguyeenx", "nguyễn");
    check("Nguyeenx", "Nguyễn");
    check("NGUYEENX", "NGUYỄN");
    check("kieemr tra", "kiểm tra");
    check("Kieemr tra Nguyeenx", "Kiểm tra Nguyễn");
    check("kieemr tra, nguyeenx!", "kiểm tra, nguyễn!");
    check("kieemr  tra", "kiểm  tra");
    check("kieemr\b", "kiể");
    check("nguyeenx\b", "nguyễ");
    check("kieemr tra\b", "kiểm tr");

    o.modernStyle = true;
    engine.configure(Method::Telex, Charset::Unicode, o);
    check("hoaf thuyr", "hoà thuỷ");
    check("hoaf thuyr khoer", "hoà thuỷ khoẻ");
    check("hoas", "hoá");
    o.modernStyle = false;

    o.spellCheck = false;
    engine.configure(Method::Telex, Charset::Unicode, o);
    check("GDDT", "GĐT");
    o.spellCheck = true;

    engine.configure(Method::VNI, Charset::Unicode, o);
    check("tie61ng Vie65t", "tiếng Việt");
    check("d9u7o72ng", "đường");
    check("kie6m3", "kiểm");
    check("nguye6n4", "nguyễn");
    engine.configure(Method::VIQR, Charset::Unicode, o);
    check("tie^'ng Vie^.t", "tiếng Việt");
    check("kie^?m", "kiểm");
    check("nguye^~n", "nguyễn");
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
