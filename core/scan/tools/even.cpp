// even find <photo.npy> <24 numbers>: the room's light across the photograph (rows × columns × 3 of 8
// bits) by the wall about the work: x and y of the work's four corners, its frame's four and a colour
// chart's four (a quad that is all -1 is none), as a line:
//   found left sides spread at_x at_y l0 … l5 r0 r1 r2 b0 b1 b2 border
// even light <light.npy> <24 numbers>: the same of the wall alone in the photograph's light (rows ×
// columns × 3 floats, nothing cut off at 1), the same line.
// even lamp <room.npy> <lit.npy> <scale> <photo.npy> <8 numbers> <focal> -: the same by the scan's pair
// (rows × columns of floats each), the work's corners and the pair's lens; the line without the colours'
// planes, `lamp` at its end.
// even apply <photo.npy> <at_x at_y l0 … l5 r0 r1 r2 b0 b1 b2>: the photograph in even light, in place.
// By the C++ core, for tools/even.py to hold against `imaging/evenness.py`.
#include "../include/frame_scan.h"
#include "../src/npy.hpp"

#include <cstdio>
#include <cstdlib>
#include <string>

int main(int argc, char** argv) {
    char error[512] = "";
    std::string what = argc > 1 ? argv[1] : "";
    if ((what == "find" || what == "light") && argc == 27) {
        cv::Mat photo = npy::load(argv[2]).mat();
        double quads[24];
        for (int i = 0; i < 24; i++) quads[i] = std::strtod(argv[3 + i], nullptr);
        frame_scan_even_field field;
        const double* surround = quads[8] < 0 ? nullptr : quads + 8;
        const double* chart = quads[16] < 0 ? nullptr : quads + 16;
        int status = what == "light"
                         ? frame_scan_even_light(photo.ptr<float>(), photo.rows, photo.cols, quads, surround, chart,
                                                 &field, error, sizeof(error))
                         : frame_scan_even_find(photo.data, photo.rows, photo.cols, quads, surround, chart, &field,
                                                error, sizeof(error));
        if (status != 0) {
            std::fprintf(stderr, "%s\n", error);
            return 1;
        }
        std::printf("%d %.10g %d %.10g %.10g %.10g", field.found, field.left, field.sides, field.spread, field.at[0],
                    field.at[1]);
        for (double v : field.light) std::printf(" %.17g", v);
        for (double v : field.red) std::printf(" %.17g", v);
        for (double v : field.blue) std::printf(" %.17g", v);
        std::printf(" %d\n", field.border);
        return 0;
    }
    if (what == "lamp" && argc == 16) {
        cv::Mat room = npy::load(argv[2]).mat(), lit = npy::load(argv[3]).mat(), photo = npy::load(argv[5]).mat();
        double work[8];
        for (int i = 0; i < 8; i++) work[i] = std::strtod(argv[6 + i], nullptr);
        frame_scan_even_field field;
        if (frame_scan_even_lamp(room.ptr<float>(), lit.ptr<float>(), room.rows, room.cols, std::strtod(argv[4], nullptr),
                                 photo.data, photo.rows, photo.cols, work, nullptr, std::strtod(argv[14], nullptr), &field,
                                 error, sizeof(error)) != 0) {
            std::fprintf(stderr, "%s\n", error);
            return 1;
        }
        std::printf("%d %.10g %d %.10g %.10g %.10g", field.found, field.left, field.sides, field.spread, field.at[0],
                    field.at[1]);
        for (double v : field.light) std::printf(" %.17g", v);
        std::printf(" %d\n", field.lamp);
        return 0;
    }
    if (what == "apply" && argc == 17) {
        cv::Mat photo = npy::load(argv[2]).mat();
        frame_scan_even_field field{};
        field.found = 1;
        field.at[0] = std::strtod(argv[3], nullptr), field.at[1] = std::strtod(argv[4], nullptr);
        for (int i = 0; i < 6; i++) field.light[i] = std::strtod(argv[5 + i], nullptr);
        for (int i = 0; i < 3; i++) field.red[i] = std::strtod(argv[11 + i], nullptr);
        for (int i = 0; i < 3; i++) field.blue[i] = std::strtod(argv[14 + i], nullptr);
        if (frame_scan_even_pixels(photo.data, photo.rows, photo.cols, &field, error, sizeof(error)) != 0) {
            std::fprintf(stderr, "%s\n", error);
            return 1;
        }
        npy::save(argv[2], photo);
        return 0;
    }
    std::fprintf(stderr, "even find <photo.npy> <24 numbers> | even apply <photo.npy> <14 numbers>\n");
    return 2;
}
