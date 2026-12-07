// glint apply <photo.npy> <length> <8 numbers | ->: the photograph (rows × columns × 3 of 8 bits) without
// the sparks of a canvas's weave within the work's corners (x and y of the four; `-` all of it), in place.
// glint length <pixels> <millimetres>: how long a line is for a work of that size (0: unknown).
// By the C++ core, for tools/glint.py to hold against `imaging/glints.py`.
#include "../include/frame_scan.h"
#include "../src/npy.hpp"

#include <cstdio>
#include <cstdlib>
#include <string>

int main(int argc, char** argv) {
    char error[512] = "";
    std::string what = argc > 1 ? argv[1] : "";
    if (what == "apply" && (argc == 5 || argc == 12)) {
        cv::Mat photo = npy::load(argv[2]).mat();
        double work[8];
        for (int i = 0; argc == 12 && i < 8; i++) work[i] = std::strtod(argv[4 + i], nullptr);
        if (frame_scan_glints_pixels(photo.data, photo.rows, photo.cols, argc == 12 ? work : nullptr,
                                     std::atoi(argv[3]), error, sizeof(error)) != 0) {
            std::fprintf(stderr, "%s\n", error);
            return 1;
        }
        npy::save(argv[2], photo);
        return 0;
    }
    if (what == "length" && argc == 4) {
        std::printf("%d\n", frame_scan_glints_length(std::strtod(argv[2], nullptr), std::strtod(argv[3], nullptr)));
        return 0;
    }
    std::fprintf(stderr, "glint apply <photo.npy> <length> <8 numbers | -> | glint length <pixels> <millimetres>\n");
    return 2;
}
