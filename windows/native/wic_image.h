#pragma once

#include <filesystem>
#include <functional>

void readWicImage(const std::filesystem::path &path,
                  const std::function<unsigned char *(int, int)> &allocate);
