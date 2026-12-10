# Compiler and linker flags shared by the eye contact scripts. Source it with ROOT set.
GAZE_CLANG_FLAGS=(
  -target arm64-apple-macos14.1 -std=gnu++20 -fobjc-arc -Os
  -I "$ROOT/Lectern/Recording/Gaze/Native"
  -I "$ROOT/Vendor/OpenCV/include/opencv4"
)
GAZE_SWIFT_FLAGS=(
  -target arm64-apple-macos14.1 -swift-version 5 -default-isolation MainActor -O
  -import-objc-header "$ROOT/Lectern/Recording/Gaze/Native/LGFramePipeline.h"
)
GAZE_LINK_FLAGS=(
  -L "$ROOT/Vendor/OpenCV/lib" -L "$ROOT/Vendor/OpenCV/lib/opencv4/3rdparty"
  -lopencv_calib3d -lopencv_features2d -lopencv_flann -lopencv_imgproc -lopencv_core
  -ltegra_hal -lc++ -lz -framework Accelerate
)
