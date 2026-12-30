#!/bin/bash
# Kiểm thử lõi (chạy được trên macOS và Linux): ASan rồi UBSan.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
CXX=${CXX:-c++}
SRC="ukengine/*.cpp core/LuxCore.cpp tests/test_core.cpp"
FL="-std=c++17 -g -funsigned-char -w -Iukengine -Icore"
$CXX $FL -fsanitize=address $SRC -o build/t_asan && ASAN_OPTIONS=detect_leaks=0 ./build/t_asan
$CXX $FL -fsanitize=undefined -fno-sanitize=alignment,vptr $SRC -o build/t_ubsan && ./build/t_ubsan
# Gõ từng phím ~4000 từ tiếng Việt thật (Telex + VNI, đổi dấu, xóa dấu, xóa lùi)
$CXX $FL -fsanitize=address ukengine/*.cpp core/LuxCore.cpp tests/test_words.cpp -o build/t_words && ASAN_OPTIONS=detect_leaks=0 ./build/t_words tests/words.tsv
