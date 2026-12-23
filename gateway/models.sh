#!/usr/bin/env bash
# Downloads the two models the recogniser uses and checks them.  Usage: models.sh <folder>
# YOLOX-S finds bottles, cups and food; PP-ResNet50 describes what they look like. Both from opencv/opencv_zoo, Apache License 2.0.
set -euo pipefail
folder="$1"; mkdir -p "$folder"; from=https://media.githubusercontent.com/media/opencv/opencv_zoo/main/models
get() { # name, path, sha256
  if ! echo "$3  $folder/$1" | sha256sum --check --status 2>/dev/null; then
    curl -fsSL --retry 3 -o "$folder/$1.part" "$from/$2"; echo "$3  $folder/$1.part" | sha256sum --check --status || { echo "$1 is damaged"; rm -f "$folder/$1.part"; exit 1; }
    mv "$folder/$1.part" "$folder/$1"
  fi
}
get detector.onnx object_detection_yolox/object_detection_yolox_2022nov.onnx c5c2d13e59ae883e6af3b45daea64af4833a4951c92d116ec270d9ddbe998063
get features.onnx image_classification_ppresnet/image_classification_ppresnet50_2022jan.onnx ad5486b0de6c2171ea4d28c734c2fb7c5f64fcdbd97180a0ef515cf4b766a405
echo "models ready in $folder"
