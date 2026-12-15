#pragma once

#include <filesystem>
#include <string>

namespace FaceFusionUtils {
inline std::filesystem::path modelPathFromUtf8(const std::string &path) {
    return std::filesystem::u8path(path);
}
}
