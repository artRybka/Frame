// The core as C: `include/frame_scan.h`.
#include "../include/frame_scan.h"

#include "npy.hpp"
#include "scan.hpp"
#include "constants.hpp"

#include <opencv2/core/utility.hpp>
#include <opencv2/geometry.hpp>
#include <opencv2/imgproc.hpp>

#include <chrono>
#include <cmath>
#include <cstdio>
#include <exception>
#include <stdexcept>
#include <string>
#include <vector>

namespace {

using Clock = std::chrono::steady_clock;

double since(Clock::time_point began) { return std::chrono::duration<double>(Clock::now() - began).count(); }

void noted(const frame::scan::Merged& merged, frame_scan_note* note) {
    if (!note) return;
    auto took = [&](const char* part) {
        auto at = merged.took.find(part);
        return at == merged.took.end() ? 0.0 : at->second;
    };
    note->used = merged.used;
    note->removed = merged.removed;
    note->doubt = merged.doubt ? 1 : 0;
    note->coloured = merged.coloured ? 1 : 0;
    note->laid = took("laid");
    note->own = took("own");
    note->layer = took("layer");
    note->mended = took("mended");
    note->whole = took("whole");
}

int failed(const char* what, char* error, int error_size) {
    if (error && error_size > 0) std::snprintf(error, static_cast<size_t>(error_size), "%s", what);
    return 1;
}

// Linear light as the 8 bits of a photograph (sRGB).
cv::Mat coded(const cv::Mat& light) {
    cv::Mat out(light.rows, light.cols, CV_8UC3);
    for (int y = 0; y < light.rows; y++) {
        const float* in = light.ptr<float>(y);
        uint8_t* o = out.ptr<uint8_t>(y);
        for (int x = 0; x < light.cols * 3; x++) {
            float v = std::min(std::max(in[x], 0.f), 1.f);
            v = v <= 0.0031308f ? v * 12.92f : 1.055f * std::pow(v, 1 / 2.4f) - 0.055f;
            o[x] = static_cast<uint8_t>(v * 255 + 0.5f);
        }
    }
    return out;
}

// A lens's bend as C says it (`frame_scan.h`).
frame::scan::Bend bend_of(double k1, const double* table, int count, double centre_x, double centre_y) {
    frame::scan::Bend bend;
    bend.k1 = k1;
    if (table && count > 0) {
        if (count < 2) throw std::runtime_error("a table of one value is none");
        bend.table.assign(table, table + count);
        bend.centre[0] = centre_x;
        bend.centre[1] = centre_y;
    }
    return bend;
}

}  // namespace

extern "C" {

int frame_scan_merge_files(const char* first, const char* const* sides, int count, const char* same,
                           const double* corners, int anyway, const char* into, frame_scan_note* note, char* error,
                           int error_size) {
    try {
        if (note) *note = frame_scan_note{};
        auto began = Clock::now();
        cv::Mat photo = npy::load(first).mat();
        std::vector<cv::Mat> others;
        for (int n = 0; n < count; n++) others.push_back(npy::load(sides[n]).mat());
        if (photo.type() != CV_8UC3) return failed("the first photograph is not rows × columns × 3 of 8 bits", error, error_size);
        for (const cv::Mat& side : others)
            if (side.type() != CV_8UC3) return failed("a side photograph is not rows × columns × 3 of 8 bits", error, error_size);
        cv::Mat beside;
        if (same) beside = npy::load(same).mat();
        if (same && beside.type() != CV_8UC3)
            return failed("the picture from the first's place is not rows × columns × 3 of 8 bits", error, error_size);
        double read = since(began);
        std::array<cv::Point2d, 4> quad;
        for (int i = 0; i < 4; i++) quad[i] = cv::Point2d(corners[2 * i], corners[2 * i + 1]);
        frame::scan::Merged merged = frame::scan::merge(photo, others, quad, anyway != 0, beside);
        noted(merged, note);
        began = Clock::now();
        npy::save(into, merged.image);
        if (note) {
            note->read = read;
            note->written = since(began);
        }
        return 0;
    } catch (const std::exception& err) {
        return failed(err.what(), error, error_size);
    } catch (...) {
        return failed("the merge failed", error, error_size);
    }
}

int frame_scan_chart_file(const char* path, const char* tables, char* error, int error_size) {
    try {
        frame::scan::Chart chart = frame::scan::Chart::read(tables);
        npy::Array read = npy::load(path);
        if (read.depth != CV_8U || read.shape.size() != 3 || read.shape[2] != 3)
            return failed("the photograph is not rows × columns × 3 of 8 bits", error, error_size);
        // On the file's own bytes: a first photograph is 144 MB of them.
        cv::Mat photo(read.shape[0], read.shape[1], CV_8UC3, read.data.data());
        frame::scan::put(photo, chart);
        npy::save(std::string(path) + ".part", photo);
        if (std::rename((std::string(path) + ".part").c_str(), path) != 0)
            return failed("the photograph could not be written", error, error_size);
        return 0;
    } catch (const std::exception& err) {
        return failed(err.what(), error, error_size);
    } catch (...) {
        return failed("the chart's colours could not be put", error, error_size);
    }
}

namespace {

cv::Mat light_of(const float* light, int rows, int columns, int channels) {
    if (!light || rows <= 0 || columns <= 0 || (channels != 3 && channels != 4))
        throw std::runtime_error("the light is not rows × columns × 3 or 4 floats");
    return cv::Mat(rows, columns, CV_32FC(channels), const_cast<float*>(light));
}

}  // namespace

int frame_scan_raw_find(const float* light, int rows, int columns, int channels, frame_scan_raw_chart* chart,
                        char* error, int error_size) {
    // (Less than nothing: as far off as `rawchart.find` lets them be.)
    return frame_scan_raw_seen(light, rows, columns, channels, -1.0, chart, error, error_size);
}

int frame_scan_raw_seen(const float* light, int rows, int columns, int channels, double most,
                        frame_scan_raw_chart* chart, char* error, int error_size) {
    try {
        cv::Mat seen = light_of(light, rows, columns, channels);
        if (channels == 4) {
            cv::Mat three;
            cv::cvtColor(seen, three, cv::COLOR_RGBA2RGB);
            seen = three;
        }
        auto found = most < 0 ? frame::scan::find_raw(seen) : frame::scan::find_raw(seen, most);
        if (chart) {
            *chart = frame_scan_raw_chart{};
            chart->found = found.found ? 1 : 0;
            for (int k = 0; k < 4; k++) chart->corners[2 * k] = found.corners[k].x, chart->corners[2 * k + 1] = found.corners[k].y;
            for (int i = 0; i < 12; i++) chart->matrix[i] = found.matrix(i / 4, i % 4);
            chart->left = found.left;
            chart->used = found.used;
        }
        return 0;
    } catch (const std::exception& err) {
        return failed(err.what(), error, error_size);
    } catch (...) {
        return failed("the chart could not be looked for", error, error_size);
    }
}

int frame_scan_raw_true(const float* light, int rows, int columns, int channels, const double* matrix,
                        unsigned char* into, char* error, int error_size) {
    try {
        if (!matrix || !into) return failed("no matrix or nowhere to write", error, error_size);
        cv::Matx34d m;
        for (int i = 0; i < 12; i++) m(i / 4, i % 4) = matrix[i];
        cv::Mat out(rows, columns, CV_8UC3, into);
        frame::scan::true_raw(light_of(light, rows, columns, channels), m, out);
        if (out.data != into) return failed("the light was not written where asked", error, error_size);
        return 0;
    } catch (const std::exception& err) {
        return failed(err.what(), error, error_size);
    } catch (...) {
        return failed("the light could not be put right", error, error_size);
    }
}

int frame_scan_bright_pixels(unsigned char* pixels, int rows, int columns, double bright, char* error,
                             int error_size) {
    try {
        if (!pixels || rows <= 0 || columns <= 0) return failed("no pixels", error, error_size);
        cv::Mat photo(rows, columns, CV_8UC3, pixels);
        frame::scan::bright(photo, bright);
        return 0;
    } catch (const std::exception& err) {
        return failed(err.what(), error, error_size);
    } catch (...) {
        return failed("the brightness could not be set", error, error_size);
    }
}

namespace {

// What `frame_scan_even_find` and `frame_scan_even_light` give of a field found.
void told_field(const frame::scan::Even& found, frame_scan_even_field* field) {
    *field = frame_scan_even_field{};
    field->found = found.found ? 1 : 0;
    for (int k = 0; k < 6; k++) field->light[k] = found.light[k];
    for (int k = 0; k < 3; k++) field->red[k] = found.red[k], field->blue[k] = found.blue[k];
    field->at[0] = found.at[0], field->at[1] = found.at[1];
    field->left = found.left;
    field->sides = found.sides;
    field->spread = found.spread;
    field->border = found.border ? 1 : 0;
}

}  // namespace

int frame_scan_even_find(const unsigned char* pixels, int rows, int columns, const double* work,
                         const double* surround, const double* chart, frame_scan_even_field* field, char* error,
                         int error_size) {
    try {
        if (!pixels || rows <= 0 || columns <= 0 || !work || !field) return failed("no pixels or no work", error, error_size);
        cv::Mat photo(rows, columns, CV_8UC3, const_cast<unsigned char*>(pixels));
        cv::Point2d quads[3][4];
        const double* given[3] = {work, surround, chart};
        for (int q = 0; q < 3; q++)
            for (int k = 0; given[q] && k < 4; k++) quads[q][k] = cv::Point2d(given[q][2 * k], given[q][2 * k + 1]);
        told_field(frame::scan::find_even(photo, quads[0], surround ? quads[1] : nullptr, chart ? quads[2] : nullptr),
                   field);
        return 0;
    } catch (const std::exception& err) {
        return failed(err.what(), error, error_size);
    } catch (...) {
        return failed("the light could not be looked at", error, error_size);
    }
}

int frame_scan_even_light(const float* light, int rows, int columns, const double* work, const double* surround,
                          const double* chart, frame_scan_even_field* field, char* error, int error_size) {
    try {
        if (!light || rows <= 0 || columns <= 0 || !work || !field) return failed("no light or no work", error, error_size);
        cv::Mat photo(rows, columns, CV_32FC3, const_cast<float*>(light));
        cv::Point2d quads[3][4];
        const double* given[3] = {work, surround, chart};
        for (int q = 0; q < 3; q++)
            for (int k = 0; given[q] && k < 4; k++) quads[q][k] = cv::Point2d(given[q][2 * k], given[q][2 * k + 1]);
        told_field(frame::scan::light_even(photo, quads[0], surround ? quads[1] : nullptr, chart ? quads[2] : nullptr),
                   field);
        return 0;
    } catch (const std::exception& err) {
        return failed(err.what(), error, error_size);
    } catch (...) {
        return failed("the light could not be looked at", error, error_size);
    }
}

int frame_scan_even_lamp(const float* room, const float* lit, int pair_rows, int pair_columns, double scale,
                         const unsigned char* pixels, int rows, int columns, const double* work,
                         const double* chart, double focal, frame_scan_even_field* field, char* error,
                         int error_size) {
    try {
        if (!room || !lit || pair_rows <= 0 || pair_columns <= 0 || !pixels || rows <= 0 || columns <= 0 || !work ||
            !field)
            return failed("no pair, no pixels or no work", error, error_size);
        cv::Mat bare(pair_rows, pair_columns, CV_32F, const_cast<float*>(room));
        cv::Mat lamp(pair_rows, pair_columns, CV_32F, const_cast<float*>(lit));
        cv::Mat photo(rows, columns, CV_8UC3, const_cast<unsigned char*>(pixels));
        cv::Point2d quads[2][4];
        const double* given[2] = {work, chart};
        for (int q = 0; q < 2; q++)
            for (int k = 0; given[q] && k < 4; k++) quads[q][k] = cv::Point2d(given[q][2 * k], given[q][2 * k + 1]);
        auto found = frame::scan::lamp_even(bare, lamp, scale, photo, quads[0], chart ? quads[1] : nullptr, focal);
        *field = frame_scan_even_field{};
        field->found = found.found ? 1 : 0;
        for (int k = 0; k < 6; k++) field->light[k] = found.light[k];
        for (int k = 0; k < 3; k++) field->red[k] = found.red[k], field->blue[k] = found.blue[k];
        field->at[0] = found.at[0], field->at[1] = found.at[1];
        field->left = found.left;
        field->sides = found.sides;
        field->spread = found.spread;
        field->lamp = found.lamp ? 1 : 0;
        return 0;
    } catch (const std::exception& err) {
        return failed(err.what(), error, error_size);
    } catch (...) {
        return failed("the lamp's light could not be looked at", error, error_size);
    }
}

int frame_scan_even_pixels(unsigned char* pixels, int rows, int columns, const frame_scan_even_field* field,
                           char* error, int error_size) {
    try {
        if (!pixels || rows <= 0 || columns <= 0 || !field) return failed("no pixels or no field", error, error_size);
        cv::Mat photo(rows, columns, CV_8UC3, pixels);
        frame::scan::Even by;
        by.found = true;
        for (int k = 0; k < 6; k++) by.light[k] = field->light[k];
        for (int k = 0; k < 3; k++) by.red[k] = field->red[k], by.blue[k] = field->blue[k];
        by.at[0] = field->at[0], by.at[1] = field->at[1];
        frame::scan::even(photo, by);
        return 0;
    } catch (const std::exception& err) {
        return failed(err.what(), error, error_size);
    } catch (...) {
        return failed("the light could not be evened", error, error_size);
    }
}

int frame_scan_raw_cells(void) { return frame::raw::CELLS * frame::raw::CELLS * frame::raw::CELLS; }

int frame_scan_raw_learn(const unsigned char* picture, const unsigned char* truth, int rows, int columns,
                         float* table, char* error, int error_size) {
    try {
        if (!picture || !truth || !table) return failed("no pictures or no table", error, error_size);
        cv::Mat a(rows, columns, CV_8UC3, const_cast<unsigned char*>(picture));
        cv::Mat b(rows, columns, CV_8UC3, const_cast<unsigned char*>(truth));
        auto learnt = frame::scan::learn(a, b);
        std::copy(learnt.begin(), learnt.end(), table);
        return 0;
    } catch (const std::exception& err) {
        return failed(err.what(), error, error_size);
    } catch (...) {
        return failed("the way could not be learnt", error, error_size);
    }
}

int frame_scan_raw_through_file(const char* path, const float* table, char* error, int error_size) {
    try {
        if (!table) return failed("no table", error, error_size);
        npy::Array read = npy::load(path);
        if (read.depth != CV_8U || read.shape.size() != 3 || read.shape[2] != 3)
            return failed("the photograph is not rows × columns × 3 of 8 bits", error, error_size);
        cv::Mat photo(read.shape[0], read.shape[1], CV_8UC3, read.data.data());
        std::vector<float> cells(table, table + size_t(frame_scan_raw_cells()) * 3);
        frame::scan::through(photo, cells);
        npy::save(std::string(path) + ".part", photo);
        if (std::rename((std::string(path) + ".part").c_str(), path) != 0)
            return failed("the photograph could not be written", error, error_size);
        return 0;
    } catch (const std::exception& err) {
        return failed(err.what(), error, error_size);
    } catch (...) {
        return failed("the photograph could not be put through the way", error, error_size);
    }
}

int frame_scan_straight_file(const char* path, double k1, const double* table, int count, double centre_x,
                             double centre_y, char* error, int error_size) {
    try {
        npy::Array read = npy::load(path);
        if (read.depth != CV_8U || read.shape.size() != 3 || read.shape[2] != 3)
            return failed("the photograph is not rows × columns × 3 of 8 bits", error, error_size);
        // Off the file's own bytes: a first photograph is 144 MB of them.
        cv::Mat photo(read.shape[0], read.shape[1], CV_8UC3, read.data.data());
        frame::scan::straight(photo, bend_of(k1, table, count, centre_x, centre_y));
        npy::save(std::string(path) + ".part", photo);
        if (std::rename((std::string(path) + ".part").c_str(), path) != 0)
            return failed("the photograph could not be written", error, error_size);
        return 0;
    } catch (const std::exception& err) {
        return failed(err.what(), error, error_size);
    } catch (...) {
        return failed("the lens's bend could not be taken out", error, error_size);
    }
}

int frame_scan_straight_pixels(unsigned char* pixels, int rows, int columns, double k1, const double* table,
                               int count, double centre_x, double centre_y, char* error, int error_size) {
    try {
        if (!pixels || rows <= 0 || columns <= 0) return failed("no picture", error, error_size);
        cv::Mat photo(rows, columns, CV_8UC3, pixels);
        cv::Mat made = photo;
        frame::scan::straight(made, bend_of(k1, table, count, centre_x, centre_y));
        made.copyTo(photo);
        return 0;
    } catch (const std::exception& err) {
        return failed(err.what(), error, error_size);
    } catch (...) {
        return failed("the lens's bend could not be taken out", error, error_size);
    }
}

int frame_scan_lens_points(double* points, int many, int columns, int rows, double k1, const double* table,
                           int count, double centre_x, double centre_y, int back, char* error, int error_size) {
    try {
        if (!points || many < 0 || rows <= 0 || columns <= 0) return failed("no points", error, error_size);
        std::vector<cv::Point2d> given;
        for (int n = 0; n < many; n++) given.emplace_back(points[2 * n], points[2 * n + 1]);
        std::vector<cv::Point2d> there =
            frame::scan::moved(given, columns, rows, bend_of(k1, table, count, centre_x, centre_y), back != 0);
        for (int n = 0; n < many; n++) {
            points[2 * n] = there[n].x;
            points[2 * n + 1] = there[n].y;
        }
        return 0;
    } catch (const std::exception& err) {
        return failed(err.what(), error, error_size);
    } catch (...) {
        return failed("the corners could not be moved", error, error_size);
    }
}

int frame_scan_made_up(int side, frame_scan_note* note, char* error, int error_size) {
    try {
        if (note) *note = frame_scan_note{};
        // `tests/test_reflections.py` `_three`: a wall with a work of
        // blocks of colour on it under glass; a lamp in the glass in the
        // first photograph, a window in the one from the left, a lamp
        // elsewhere in the one from the right.
        const int h = std::max(side, 700), w = h * 11 / 14;
        const double by = h / 1400.0;
        auto at = [&](int v) { return static_cast<int>(std::lround(v * by)); };
        const cv::Rect work(at(200), at(250), at(700), at(900));
        cv::RNG rng(7);
        cv::Mat scene(h, w, CV_32FC3), grain(h, w, CV_32FC3);
        rng.fill(grain, cv::RNG::NORMAL, 0.0, 0.01);
        scene = cv::Scalar::all(0.35);
        scene += grain;
        cv::Mat blocks(30, 24, CV_32FC3), painted;
        rng.fill(blocks, cv::RNG::UNIFORM, 0.02, 0.55);
        cv::resize(blocks, painted, work.size(), 0, 0, cv::INTER_CUBIC);
        cv::Mat rough(painted.size(), CV_32FC3);
        rng.fill(rough, cv::RNG::NORMAL, 0.0, 0.03);
        painted += rough;
        cv::max(painted, 0.01, painted);
        cv::min(painted, 0.7, painted);
        painted.copyTo(scene(work));

        auto glass = [&](float veil, const cv::Rect* window, const cv::Point* lamp) {
            cv::Mat light = cv::Mat::zeros(h, w, CV_32FC3);
            light(work) = cv::Scalar::all(veil);
            if (window) light(*window) += cv::Scalar(0.30, 0.33, 0.38);
            if (lamp)
                for (int y = work.y; y < work.y + work.height; y++) {
                    cv::Vec3f* row = light.ptr<cv::Vec3f>(y);
                    for (int x = work.x; x < work.x + work.width; x++) {
                        double dx = (x - lamp->x) / (120 * by), dy = (y - lamp->y) / (90 * by);
                        float blob = static_cast<float>(std::exp(-(dx * dx + dy * dy)) * 0.45);
                        row[x] += cv::Vec3f(blob, blob, blob);
                    }
                }
            return light;
        };
        auto from_side = [&](const cv::Mat& light, int lean, float gain) {
            cv::Point2f src[4] = {{0, 0}, {float(w), 0}, {float(w), float(h)}, {0, float(h)}};
            float a = float(at(60)), b = float(at(160)), c = float(at(90));
            cv::Point2f left[4] = {{a, 0}, {w - b, c}, {w - b, h - c}, {a, float(h)}};
            cv::Point2f right[4] = {{b, c}, {w - a, 0}, {w - a, float(h)}, {b, h - c}};
            cv::Mat seen;
            cv::warpPerspective(light, seen, cv::getPerspectiveTransform(src, lean < 0 ? left : right),
                                cv::Size(w, h), cv::INTER_LINEAR, cv::BORDER_CONSTANT, cv::Scalar::all(0.3));
            return cv::Mat(seen * gain);
        };
        cv::Point lamp(at(520), at(600)), other(at(300), at(950));
        cv::Rect window(at(560), at(300), at(300), at(320));
        cv::Mat first = coded(scene + glass(0.14f, nullptr, &lamp));
        std::vector<cv::Mat> sides = {
            coded(from_side(scene + glass(0.03f, &window, nullptr), -1, 0.9f)),
            coded(from_side(scene + glass(0.04f, nullptr, &other), 1, 1.1f)),
        };
        std::array<cv::Point2d, 4> quad = {
            cv::Point2d(double(work.x) / w, double(work.y) / h),
            cv::Point2d(double(work.x + work.width) / w, double(work.y) / h),
            cv::Point2d(double(work.x + work.width) / w, double(work.y + work.height) / h),
            cv::Point2d(double(work.x) / w, double(work.y + work.height) / h),
        };
        noted(frame::scan::merge(first, sides, quad, false), note);
        return 0;
    } catch (const std::exception& err) {
        return failed(err.what(), error, error_size);
    } catch (...) {
        return failed("the merge failed", error, error_size);
    }
}

void frame_scan_threads(int threads) { cv::setNumThreads(threads > 0 ? threads : -1); }

const char* frame_scan_built(void) {
    static const std::string said = std::string("OpenCV ") + CV_VERSION + ", " +
                                    std::to_string(cv::getNumThreads()) + " thread(s) of " +
                                    std::to_string(cv::getNumberOfCPUs()) + " core(s)";
    return said.c_str();
}

}  // extern "C"
