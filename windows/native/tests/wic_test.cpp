#include "wic_image.h"

#include <filesystem>
#include <fstream>
#include <iostream>
#include <iterator>
#include <stdexcept>
#include <string>
#include <vector>

namespace {
struct Image {
    int width = 0;
    int height = 0;
    std::vector<unsigned char> data;
};

Image load(const std::filesystem::path &path) {
    Image image;
    readWicImage(path, [&image](int width, int height) {
        image.width = width;
        image.height = height;
        image.data.resize(static_cast<size_t>(width) * height * 3);
        return image.data.data();
    });
    return image;
}

int run(const std::filesystem::path &input, const std::filesystem::path &directory) {
    std::ifstream file(input, std::ios::binary);
    std::vector<unsigned char> jpeg((std::istreambuf_iterator<char>(file)), {});
    if (jpeg.size() < 2 || jpeg[0] != 0xff || jpeg[1] != 0xd8) {
        throw std::runtime_error("Invalid JPEG fixture");
    }
    const Image original = load(input);
    if (original.width != 16 || original.height != 8) throw std::runtime_error("Incorrect JPEG dimensions");
    std::filesystem::create_directories(directory);
    for (unsigned char code = 1; code <= 8; ++code) {
        std::vector<unsigned char> exif = {
            0xff, 0xe1, 0x00, 0x22, 'E', 'x', 'i', 'f', 0x00, 0x00,
            'I', 'I', 0x2a, 0x00, 0x08, 0x00, 0x00, 0x00,
            0x01, 0x00, 0x12, 0x01, 0x03, 0x00, 0x01, 0x00, 0x00, 0x00,
            code, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00
        };
        const auto path = directory / std::filesystem::u8path("方向" + std::to_string(code) + ".jpg");
        std::ofstream output(path, std::ios::binary);
        output.write(reinterpret_cast<const char *>(jpeg.data()), 2);
        output.write(reinterpret_cast<const char *>(exif.data()), static_cast<std::streamsize>(exif.size()));
        output.write(reinterpret_cast<const char *>(jpeg.data() + 2), static_cast<std::streamsize>(jpeg.size() - 2));
        output.close();
        if (!output) throw std::runtime_error("Cannot write EXIF fixture");
        const Image rotated = load(path);
        const bool swapped = code >= 5;
        if (rotated.width != (swapped ? original.height : original.width) ||
            rotated.height != (swapped ? original.width : original.height)) {
            throw std::runtime_error("Incorrect EXIF image dimensions: " + std::to_string(code));
        }
        for (int y = 0; y < rotated.height; ++y) {
            for (int x = 0; x < rotated.width; ++x) {
                int sx = x, sy = y;
                switch (code) {
                case 2: sx = original.width - 1 - x; break;
                case 3: sx = original.width - 1 - x; sy = original.height - 1 - y; break;
                case 4: sy = original.height - 1 - y; break;
                case 5: sx = y; sy = x; break;
                case 6: sx = y; sy = original.height - 1 - x; break;
                case 7: sx = original.width - 1 - y; sy = original.height - 1 - x; break;
                case 8: sx = original.width - 1 - y; sy = x; break;
                }
                for (int c = 0; c < 3; ++c) {
                    if (rotated.data[(y * rotated.width + x) * 3 + c] !=
                        original.data[(sy * original.width + sx) * 3 + c]) {
                        throw std::runtime_error("Incorrect EXIF image orientation " + std::to_string(code) +
                            " at " + std::to_string(x) + "," + std::to_string(y));
                    }
                }
            }
        }
    }
    return 0;
}
}

int wmain(int argc, wchar_t **argv) {
    if (argc != 2 && argc != 3) return 2;
    try {
        if (argc == 2) {
            const Image image = load(argv[1]);
            if (image.width != 16 || image.height != 8 || image.data.empty()) return 1;
            return 0;
        }
        return run(argv[1], argv[2]);
    } catch (const std::exception &error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
