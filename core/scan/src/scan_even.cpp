// The room's light taken out of a photograph of a work, told by the wall
// around it: `imaging/evenness.py` is what this does and why (Mateusz
// 2026-12-05 17:21 UTC, shown the trial on his forest: "Próba którą
// pokazałeś wygląda super"). Checked against it with tools/even.py.
#include "scan.hpp"

#include "constants.hpp"

#include <opencv2/core/utility.hpp>
#include <opencv2/imgproc.hpp>

#include <algorithm>
#include <cmath>
#include <stdexcept>

namespace frame::scan {

namespace {

using namespace frame::even;

double linear8(double code) {
    double c = code / 255.0;
    return c <= 0.04045 ? c / 12.92 : std::pow((c + 0.055) / 1.055, 2.4);
}

double coded(double light) {
    double x = std::min(std::max(light, 0.0), 1.0);
    return 255.0 * (x <= 0.0031308 ? x * 12.92 : 1.055 * std::pow(x, 1 / 2.4) - 0.055);
}

uint8_t byte(double v) { return static_cast<uint8_t>(std::min(std::max(std::nearbyint(v), 0.0), 255.0)); }

double median(std::vector<double> v) {
    // As NumPy: the middle one, or the mean of the two in the middle.
    std::sort(v.begin(), v.end());
    size_t n = v.size();
    return n % 2 ? v[n / 2] : (v[n / 2 - 1] + v[n / 2]) / 2;
}

// `evenness._grown` and `_inside`: the places within `quad` (pixels) with
// each corner `by` of its size further from its middle.
cv::Mat inside(const cv::Point2d quad[4], double by, cv::Size size) {
    cv::Point2d middle(0, 0);
    for (int k = 0; k < 4; k++) middle += quad[k];
    middle *= 0.25;
    std::vector<cv::Point> corners(4);
    for (int k = 0; k < 4; k++) {
        cv::Point2d p = middle + (quad[k] - middle) * (1 + 2 * by);
        corners[k] = cv::Point(int(std::nearbyint(p.x)), int(std::nearbyint(p.y)));
    }
    cv::Mat mask = cv::Mat::zeros(size, CV_8U);
    cv::fillConvexPoly(mask, corners, cv::Scalar(1));
    return mask;
}

double poly(const double c[6], double x, double y) {
    return c[0] + c[1] * x + c[2] * y + c[3] * x * x + c[4] * x * y + c[5] * y * y;
}

// The least squares of `wanted` as the `terms` of `all` (six a place),
// each place counting as its `weight` (`numpy.linalg.lstsq` of both sides
// times it).
std::vector<double> solved(const std::vector<std::array<double, 6>>& all, const std::vector<int>& terms,
                           const std::vector<double>& wanted, const std::vector<double>& weight) {
    const int n = int(terms.size());
    cv::Mat normal = cv::Mat::zeros(n, n, CV_64F), right = cv::Mat::zeros(n, 1, CV_64F);
    for (size_t i = 0; i < all.size(); i++) {
        double w = weight[i] * weight[i];
        for (int a = 0; a < n; a++) {
            double given = all[i][terms[a]] * w;
            right.at<double>(a) += given * wanted[i];
            for (int b = a; b < n; b++) normal.at<double>(a, b) += given * all[i][terms[b]];
        }
    }
    for (int a = 0; a < n; a++)
        for (int b = 0; b < a; b++) normal.at<double>(a, b) = normal.at<double>(b, a);
    cv::Mat answer;
    cv::solve(normal, right, answer, cv::DECOMP_SVD);
    return std::vector<double>(answer.ptr<double>(), answer.ptr<double>() + n);
}

double rounded(double v, double places) { return std::round(v * places) / places; }

}  // namespace

Even find_even(const cv::Mat& picture, const cv::Point2d work[4], const cv::Point2d* surround,
               const cv::Point2d* chart) {
    if (picture.type() != CV_8UC3) throw std::runtime_error("even: the photograph is not rows × columns × 3 of 8 bits");
    Even none;
    double scale = std::min(1.0, double(SIDE) / std::max(picture.rows, picture.cols));
    cv::Mat small = picture;
    if (scale < 1) {
        cv::Size size(std::max(1, int(std::nearbyint(picture.cols * scale))),
                      std::max(1, int(std::nearbyint(picture.rows * scale))));
        cv::resize(picture, small, size, 0, 0, cv::INTER_AREA);
    }
    const int rows = small.rows, columns = small.cols;
    double lin[256];
    for (int v = 0; v < 256; v++) lin[v] = linear8(v);

    cv::Point2d outer[4], charted[4];
    for (int k = 0; k < 4; k++) {
        const cv::Point2d& p = surround ? surround[k] : work[k];
        outer[k] = cv::Point2d(p.x * columns, p.y * rows);
        if (chart) charted[k] = cv::Point2d(chart[k].x * columns, chart[k].y * rows);
    }
    cv::Mat far = inside(outer, RING_FAR, small.size()), near = inside(outer, RING_NEAR, small.size());
    cv::Mat about = chart ? inside(charted, CHART_ABOUT, small.size()) : cv::Mat();

    // The ring's places, a row after another.
    std::vector<int> xs, ys;
    std::vector<cv::Vec3d> there;
    for (int y = 0; y < rows; y++) {
        const auto* p = small.ptr<cv::Vec3b>(y);
        const uchar *f = far.ptr<uchar>(y), *n = near.ptr<uchar>(y), *a = chart ? about.ptr<uchar>(y) : nullptr;
        for (int x = 0; x < columns; x++) {
            if (!f[x] || n[x] || (a && a[x])) continue;
            cv::Vec3d c(lin[p[x][0]], lin[p[x][1]], lin[p[x][2]]);
            double seen = c[0] * LUMA[0] + c[1] * LUMA[1] + c[2] * LUMA[2];
            double most = std::max(std::max(c[0], c[1]), c[2]), least = std::min(std::min(c[0], c[1]), c[2]);
            if (!(seen > DARK) || !(most < TOP) || !(least > 0)) continue;
            xs.push_back(x), ys.push_back(y), there.push_back(c);
        }
    }
    if (int(xs.size()) < 4 * SIDE_FEW) return none;
    std::vector<double> red(xs.size()), blue(xs.size());
    for (size_t i = 0; i < xs.size(); i++) {
        red[i] = std::log(there[i][0] / there[i][1]);
        blue[i] = std::log(there[i][2] / there[i][1]);
    }
    const double red_mid = median(red), blue_mid = median(blue);
    size_t kept = 0;
    for (size_t i = 0; i < xs.size(); i++) {
        if (!(std::abs(red[i] - red_mid) < TINT) || !(std::abs(blue[i] - blue_mid) < TINT)) continue;
        xs[kept] = xs[i], ys[kept] = ys[i], there[kept] = there[i], red[kept] = red[i], blue[kept] = blue[i];
        kept++;
    }
    xs.resize(kept), ys.resize(kept), there.resize(kept), red.resize(kept), blue.resize(kept);

    // Which sides of the work the wall shows on.
    double x0 = outer[0].x, x1 = outer[0].x, y0 = outer[0].y, y1 = outer[0].y;
    for (int k = 1; k < 4; k++) {
        x0 = std::min(x0, outer[k].x), x1 = std::max(x1, outer[k].x);
        y0 = std::min(y0, outer[k].y), y1 = std::max(y1, outer[k].y);
    }
    int count[4] = {0, 0, 0, 0};
    for (size_t i = 0; i < kept; i++) {
        bool beside = ys[i] >= y0 && ys[i] <= y1, over = xs[i] >= x0 && xs[i] <= x1;
        if (beside && xs[i] < x0) count[0]++;
        if (beside && xs[i] > x1) count[1]++;
        if (over && ys[i] < y0) count[2]++;
        if (over && ys[i] > y1) count[3]++;
    }
    const bool left = count[0] >= SIDE_FEW, right = count[1] >= SIDE_FEW, above = count[2] >= SIDE_FEW,
               below = count[3] >= SIDE_FEW;
    const int sides = int(left) + int(right) + int(above) + int(below);
    // `evenness._terms`.
    if (sides < SIDES_LEAST) return none;
    std::vector<int> terms = {0, 1, 2};
    if (sides >= 3) terms = {0, 1, 2, 3, 4, 5};
    else if (left && right) terms = {0, 1, 2, 5};
    else if (above && below) terms = {0, 1, 2, 3};

    std::vector<std::array<double, 6>> all(kept);
    std::vector<double> wanted(kept);
    for (size_t i = 0; i < kept; i++) {
        double x = (xs[i] + 0.5) / columns - 0.5, y = (ys[i] + 0.5) / rows - 0.5;
        all[i] = {1.0, x, y, x * x, x * y, y * y};
        wanted[i] = std::log(there[i][0] * LUMA[0] + there[i][1] * LUMA[1] + there[i][2] * LUMA[2]);
    }
    // `evenness._fitted`: what is far off counts less each round.
    std::vector<double> weight(kept, 1.0), answer, off(kept);
    double error = ERROR_LEAST;
    for (int round = 0; round < ROUNDS; round++) {
        answer = solved(all, terms, wanted, weight);
        for (size_t i = 0; i < kept; i++) {
            double fitted = 0;
            for (size_t t = 0; t < terms.size(); t++) fitted += all[i][terms[t]] * answer[t];
            off[i] = std::abs(wanted[i] - fitted);
        }
        error = std::max(1.4826 * median(off), ERROR_LEAST);
        for (size_t i = 0; i < kept; i++) weight[i] = 1 / std::max(1.0, off[i] / (ODD * error));
    }
    if (error > LEFT_MOST) return none;
    double field[6] = {0, 0, 0, 0, 0, 0};
    for (size_t t = 0; t < terms.size(); t++) field[terms[t]] = answer[t];
    const std::vector<int> flat = {0, 1, 2};
    auto red_plane = solved(all, flat, red, weight), blue_plane = solved(all, flat, blue, weight);
    for (int k = 1; k < 3; k++) {
        red_plane[k] = std::min(std::max(red_plane[k], -TINT_MOST), TINT_MOST);
        blue_plane[k] = std::min(std::max(blue_plane[k], -TINT_MOST), TINT_MOST);
    }

    cv::Point2d middle(0, 0), at(0, 0);
    for (int k = 0; k < 4; k++) middle += work[k] * 0.25;
    if (chart) {
        for (int k = 0; k < 4; k++) at += chart[k] * 0.25;
    } else {
        at = middle;
    }
    double low = 0, high = 0;
    for (int k = 0; k < 9; k++) {
        cv::Point2d p = k < 4 ? work[k] : k == 4 ? middle : (work[k - 5] + work[(k - 4) % 4]) * 0.5;
        double log = poly(field, p.x - 0.5, p.y - 0.5);
        low = k ? std::min(low, log) : log, high = k ? std::max(high, log) : log;
    }
    const double spread = std::exp(high - low);
    if (spread > SPREAD_MOST) return none;

    Even found;
    found.found = true;
    for (int k = 0; k < 6; k++) found.light[k] = rounded(field[k], 1e6);
    for (int k = 0; k < 3; k++) found.red[k] = rounded(red_plane[k], 1e6), found.blue[k] = rounded(blue_plane[k], 1e6);
    found.at[0] = rounded(at.x, 1e5), found.at[1] = rounded(at.y, 1e5);
    found.left = rounded(error, 1e4);
    found.sides = sides;
    found.spread = rounded(spread, 1e3);
    return found;
}

void even(cv::Mat& photo, const Even& field) {
    if (photo.type() != CV_8UC3) throw std::runtime_error("even: the photograph is not rows × columns × 3 of 8 bits");
    const int rows = photo.rows, columns = photo.cols;
    const double ax = field.at[0] - 0.5, ay = field.at[1] - 0.5;
    std::vector<double> xs(columns), ys(rows), across[2], down[2];
    for (int x = 0; x < columns; x++) xs[x] = (x + 0.5) / columns - 0.5;
    for (int y = 0; y < rows; y++) ys[y] = (y + 0.5) / rows - 0.5;
    // The colour's planes, a column's share times a row's.
    for (int k = 0; k < 2; k++) {
        const double* c = k ? field.blue : field.red;
        across[k].resize(columns), down[k].resize(rows);
        for (int x = 0; x < columns; x++) across[k][x] = std::exp(-(c[1] * (xs[x] - ax)));
        for (int y = 0; y < rows; y++) down[k][y] = std::exp(-(c[2] * (ys[y] - ay)));
    }
    float lin[256];
    for (int v = 0; v < 256; v++) lin[v] = float(linear8(v));
    const double most = std::log(GAIN_MOST), there = poly(field.light, ax, ay);
    const float luma[3] = {float(LUMA[0]), float(LUMA[1]), float(LUMA[2])};
    cv::parallel_for_(cv::Range(0, rows), [&](const cv::Range& range) {
        for (int row = range.start; row < range.end; row++) {
            auto* p = photo.ptr<cv::Vec3b>(row);
            const double y = ys[row];
            for (int column = 0; column < columns; column++) {
                const double here = poly(field.light, xs[column], y);
                const double gain = std::exp(std::min(std::max(there - here, -most), most));
                float c[3] = {lin[p[column][0]] * float(gain * across[0][column] * down[0][row]),
                              lin[p[column][1]] * float(gain),
                              lin[p[column][2]] * float(gain * across[1][column] * down[1][row])};
                // `rawchart.within`: a colour past what can be shown towards its grey.
                float grey = std::min(std::max(c[0] * luma[0] + c[1] * luma[1] + c[2] * luma[2], 0.f), 1.f);
                float high = std::max(std::max(c[0], c[1]), c[2]);
                double over = high > 1 ? (double(high) - 1) / std::max(double(high - grey), 1e-6) : 0.0;
                double towards = std::min(std::max(over, 0.0), 1.0);
                for (int k = 0; k < 3; k++)
                    p[column][k] = byte(coded(double(c[k]) + towards * double(grey - c[k])));
            }
        }
    });
}

}  // namespace frame::scan
