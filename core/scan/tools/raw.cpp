// raw find <light.npy> [most]: the colour chart in the sensor's light (rows × columns × 3 floats; `most`:
//   how far off its patches may be, for the camera's running picture), as a line:
//   found left used m00 … m23 x0 y0 … x3 y3
// raw true <light.npy> <out.npy> m00 … m23: the light as true light, sRGB 8 bits.
// raw bright <photo.npy> <bright>: the photograph (8 bits) as light as that, in place.
// raw learn <picture.npy> <truth.npy> <table.npy>, raw through <photo.npy> <table.npy> (in place).
// By the C++ core, for tools/raw.py to hold against `imaging/rawchart.py` and `imaging/brightness.py`.
#include "../include/frame_scan.h"
#include "../src/npy.hpp"

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>

int main(int argc, char** argv) {
    char error[512] = "";
    std::string what = argc > 1 ? argv[1] : "";
    if (what == "find" && (argc == 3 || argc == 4)) {
        cv::Mat light = npy::load(argv[2]).mat();
        frame_scan_raw_chart chart;
        int status = argc == 4
            ? frame_scan_raw_seen(light.ptr<float>(), light.rows, light.cols, light.channels(),
                                  std::strtod(argv[3], nullptr), &chart, error, sizeof(error))
            : frame_scan_raw_find(light.ptr<float>(), light.rows, light.cols, light.channels(), &chart, error,
                                  sizeof(error));
        if (status != 0) {
            std::fprintf(stderr, "%s\n", error);
            return 1;
        }
        std::printf("%d %.10g %d", chart.found, chart.left, chart.used);
        for (double m : chart.matrix) std::printf(" %.17g", m);
        for (double c : chart.corners) std::printf(" %.10g", c);
        std::printf("\n");
        return 0;
    }
    if (what == "true" && argc == 16) {
        cv::Mat light = npy::load(argv[2]).mat();
        double m[12];
        for (int i = 0; i < 12; i++) m[i] = std::strtod(argv[4 + i], nullptr);
        cv::Mat out(light.rows, light.cols, CV_8UC3);
        if (frame_scan_raw_true(light.ptr<float>(), light.rows, light.cols, light.channels(), m, out.data, error,
                                sizeof(error)) != 0) {
            std::fprintf(stderr, "%s\n", error);
            return 1;
        }
        npy::save(argv[3], out);
        return 0;
    }
    if (what == "bright" && argc == 4) {
        cv::Mat photo = npy::load(argv[2]).mat();
        if (frame_scan_bright_pixels(photo.data, photo.rows, photo.cols, std::strtod(argv[3], nullptr), error,
                                     sizeof(error)) != 0) {
            std::fprintf(stderr, "%s\n", error);
            return 1;
        }
        npy::save(argv[2], photo);
        return 0;
    }
    if (what == "learn" && argc == 5) {
        cv::Mat a = npy::load(argv[2]).mat(), b = npy::load(argv[3]).mat();
        cv::Mat table(frame_scan_raw_cells(), 3, CV_32F);
        if (frame_scan_raw_learn(a.data, b.data, a.rows, a.cols, table.ptr<float>(), error, sizeof(error)) != 0) {
            std::fprintf(stderr, "%s\n", error);
            return 1;
        }
        npy::save(argv[4], table);
        return 0;
    }
    if (what == "through" && argc == 4) {
        cv::Mat table = npy::load(argv[3]).mat();
        if (frame_scan_raw_through_file(argv[2], table.ptr<float>(), error, sizeof(error)) != 0) {
            std::fprintf(stderr, "%s\n", error);
            return 1;
        }
        return 0;
    }
    std::fprintf(stderr, "raw find|true|bright|learn|through …\n");
    return 2;
}
