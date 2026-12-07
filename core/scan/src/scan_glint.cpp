// The sparks of a canvas's weave taken out of a scan: `imaging/glints.py`,
// step for step and under its names; what each is for is told there.
#include "scan_detail.hpp"

#include <opencv2/imgproc.hpp>

#include <algorithm>
#include <cmath>

namespace frame::scan {

namespace G = frame::glint;
using namespace np;

/// `glints.length`.
int glint_length(double pixels, double millimetres) {
    if (!(millimetres > 0) || !(pixels > 0)) return G::LENGTH;
    int told = static_cast<int>(G::SPAN * pixels / millimetres / 2 + 0.5) * 2 + 1;
    return std::max(G::LENGTH_LEAST, std::min(G::LENGTH, told));
}

/// `_lines`.
static std::vector<Mat> lines(int length) {
    std::vector<Mat> out;
    double middle = (length - 1) / 2.0;
    for (int k = 0; k < G::WAYS; k++) {
        double angle = CV_PI * k / G::WAYS;
        double dx = std::cos(angle) * middle, dy = std::sin(angle) * middle;
        Mat kernel = Mat::zeros(length, length, CV_8U);
        cv::line(kernel, cv::Point(static_cast<int>(std::nearbyint(middle - dx)), static_cast<int>(std::nearbyint(middle - dy))),
                 cv::Point(static_cast<int>(std::nearbyint(middle + dx)), static_cast<int>(std::nearbyint(middle + dy))),
                 cv::Scalar(1), 1);
        out.push_back(kernel);
    }
    return out;
}

static inline float step(float x) {
    x = clipf(x, 0.f, 1.f);
    return x * x * (3.f - 2.f * x);
}

/// `taken`: the sparks' light in `light` (linear, H × W × 3 floats).
static Mat taken(const Mat& light, int length) {
    std::vector<Mat> channels;
    cv::split(light, channels);
    std::vector<Mat> base(3);
    const auto kernels = lines(length);
    for (int c = 0; c < 3; c++) {
        for (const Mat& kernel : kernels) {
            Mat opened;
            cv::morphologyEx(channels[c], opened, cv::MORPH_OPEN, kernel);
            if (base[c].empty()) base[c] = opened;
            else cv::max(base[c], opened, base[c]);
        }
    }
    int h = light.rows, w = light.cols;
    Mat spark(h, w, CV_32F);
    const float low = static_cast<float>(G::LOW), rel = static_cast<float>(G::REL);
    const float soft = static_cast<float>(G::SOFT - 1), white = static_cast<float>(G::WHITE);
    rows(h, [&](int y) {
        const float* l = light.ptr<float>(y);
        const float* b0 = base[0].ptr<float>(y);
        const float* b1 = base[1].ptr<float>(y);
        const float* b2 = base[2].ptr<float>(y);
        float* s = spark.ptr<float>(y);
        for (int x = 0; x < w; x++) {
            float o0 = l[3 * x] - b0[x], o1 = l[3 * x + 1] - b1[x], o2 = l[3 * x + 2] - b2[x];
            float much = (o0 + o1 + o2) / 3.f, under = (b0[x] + b1[x] + b2[x]) / 3.f;
            float least = low + rel * under;
            float is = step((much - least) / (least * soft));
            float pale = std::min(o0, std::min(o1, o2)) / std::max(std::max(o0, std::max(o1, o2)), 1e-6f);
            s[x] = is * step((pale - white) / white);
        }
    });
    cv::dilate(spark, spark, Mat::ones(3, 3, CV_8U));
    cv::GaussianBlur(spark, spark, cv::Size(G::BLUR_WIDE, G::BLUR_WIDE), G::BLUR);
    Mat off(h, w, CV_32FC3);
    const float keep = static_cast<float>(G::KEEP);
    rows(h, [&](int y) {
        const float* l = light.ptr<float>(y);
        const float* b0 = base[0].ptr<float>(y);
        const float* b1 = base[1].ptr<float>(y);
        const float* b2 = base[2].ptr<float>(y);
        const float* s = spark.ptr<float>(y);
        float* o = off.ptr<float>(y);
        for (int x = 0; x < w; x++) {
            float o0 = l[3 * x] - b0[x], o1 = l[3 * x + 1] - b1[x], o2 = l[3 * x + 2] - b2[x];
            float much = (o0 + o1 + o2) / 3.f, under = (b0[x] + b1[x] + b2[x]) / 3.f;
            float least = low + rel * under;
            float stays = std::min(1.f, keep * least / std::max(much, 1e-6f));
            float goes = (1.f - stays) * clipf(s[x], 0.f, 1.f);
            o[3 * x] = o0 * goes, o[3 * x + 1] = o1 * goes, o[3 * x + 2] = o2 * goes;
        }
    });
    return off;
}

/// `glints.apply`, in place. A band of the work at a time, each read with
/// what is about it as it was (`MARGIN`, more than a line and the edge
/// reach): the same to the level as the whole at once, in a phone's memory.
void glints(Mat& photo, const cv::Point2d* work, int length) {
    int rows_ = photo.rows, columns = photo.cols;
    int top = 0, bottom = rows_, left = 0, right = columns;
    if (work) {
        double x0 = 1, x1 = 0, y0 = 1, y1 = 0;
        for (int k = 0; k < 4; k++) {
            double x = std::min(1.0, std::max(0.0, work[k].x)), y = std::min(1.0, std::max(0.0, work[k].y));
            x0 = std::min(x0, x), x1 = std::max(x1, x), y0 = std::min(y0, y), y1 = std::max(y1, y);
        }
        top = static_cast<int>(y0 * rows_), bottom = static_cast<int>(y1 * rows_);
        left = static_cast<int>(x0 * columns), right = static_cast<int>(x1 * columns);
    }
    if (bottom - top < length || right - left < length) return;
    const int margin = G::MARGIN, band = 256;  // a band is taller than the margin
    int le = std::max(0, left - margin), r = std::min(columns, right + margin);
    Mat held;  // the rows above a band as they were, before the band above was changed
    for (int from = top; from < bottom; from += band) {
        int to = std::min(bottom, from + band);
        int t = std::max(0, from - margin), b = std::min(rows_, to + margin);
        Mat part = photo(cv::Rect(le, t, r - le, b - t));
        Mat read = part;
        if (!held.empty()) {
            read = part.clone();
            held.copyTo(read.rowRange(0, held.rows));
        }
        Mat light = linear(read);
        if (to < bottom) held = photo(cv::Rect(le, to - margin, r - le, margin)).clone();
        Mat off = taken(light, length);
        Mat made = srgb(light - off);
        rows(to - from, [&](int i) {
            int y = from - t + i;
            const float* o = off.ptr<float>(y);
            const uint8_t* m = made.ptr<uint8_t>(y);
            uint8_t* p = part.ptr<uint8_t>(y);
            for (int x = left - le; x < right - le; x++) {
                if (std::max(o[3 * x], std::max(o[3 * x + 1], o[3 * x + 2])) > 0.f) {
                    p[3 * x] = m[3 * x], p[3 * x + 1] = m[3 * x + 1], p[3 * x + 2] = m[3 * x + 2];
                }
            }
        });
    }
}

}  // namespace frame::scan
