#!/bin/bash
set -euo pipefail
mkdir -p ios/Frameworks build
while read -r name checksum; do
    archive="build/$name.zip"
    curl -fsSL --retry 3 "https://github.com/tylerjonesio/ffmpeg-kit-spm/releases/download/min.v5.1.2.6/$name.xcframework.zip" -o "$archive"
    echo "$checksum  $archive" | shasum -a 256 -c -
    unzip -oq "$archive" -d ios/Frameworks
done <<'CHECKSUMS'
ffmpegkit eb3fa0a08fa7477ab38a8c43af7061e257f623ee58818f397f2db9aba31ef335
libavcodec 10ff17871015a75a83e1d9572d159b3752d47d78a94561ad14805a67b2660684
libavdevice 3dad9b09ba13553e1be34df5ce266a7b2b69c193e15eae3e6f5d5403c34f465a
libavfilter 17159b2cc5a91e7a47b9650f55f55eded9943745b880c90a2a7c4c6ac901abb4
libavformat ebc5e8ae76a4f5a47a3141abbad562a64a76c4d47d9460ecbcfab84f20487179
libavutil 3b9f6a744ea0c2a5c3b571afac3956616efddfada67b77229830ce0c1c8336d7
libswresample 514647ce7c334dbae57c8fa0892130d4d19bf11b26acac85d750c5842a54e2c7
libswscale 6a93db66a432f1daf38080a5eaff0de93eecc11ffa0d709e07637dc8804fd1f0
CHECKSUMS
