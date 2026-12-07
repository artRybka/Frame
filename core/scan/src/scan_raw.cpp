// A colour chart read in the sensor's light on the phone, and how light the
// work is then shown: `imaging/rawchart.py` and `imaging/brightness.py` are
// what this does and why (Mateusz 2026-12-05 09:08 UTC: "Musimy przepisać
// szukanie karty i korektę koloru na telefon"). Checked against them with
// tools/raw.py.
#include "scan.hpp"

#include "constants.hpp"

#include <opencv2/core/utility.hpp>
#include <opencv2/imgproc.hpp>
#include <opencv2/objdetect/mcc_checker_detector.hpp>

#include <algorithm>
#include <cmath>
#include <stdexcept>

namespace frame::scan {

namespace {

using namespace frame::raw;

double linear8(double code) {
    double c = code / 255.0;
    return c <= 0.04045 ? c / 12.92 : std::pow((c + 0.055) / 1.055, 2.4);
}

double coded(double light) {
    double x = std::min(std::max(light, 0.0), 1.0);
    return 255.0 * (x <= 0.0031308 ? x * 12.92 : 1.055 * std::pow(x, 1 / 2.4) - 0.055);
}

uint8_t byte(double v) { return static_cast<uint8_t>(std::min(std::max(std::nearbyint(v), 0.0), 255.0)); }

// OKLab as `imaging/color.py` has it, of linear light.
cv::Vec3d oklab(const cv::Vec3d& c) {
    const double M1[3][3] = {{0.4122214708, 0.5363325363, 0.0514459929},
                             {0.2119034982, 0.6806995451, 0.1073969566},
                             {0.0883024619, 0.2817188376, 0.6299787005}};
    const double M2[3][3] = {{0.2104542553, 0.7936177850, -0.0040720468},
                             {1.9779984951, -2.4285922050, 0.4505937099},
                             {0.0259040371, 0.7827717662, -0.8086757660}};
    double lms[3];
    for (int i = 0; i < 3; i++) lms[i] = std::cbrt(M1[i][0] * c[0] + M1[i][1] * c[1] + M1[i][2] * c[2]);
    cv::Vec3d out;
    for (int i = 0; i < 3; i++) out[i] = M2[i][0] * lms[0] + M2[i][1] * lms[1] + M2[i][2] * lms[2];
    return out;
}

// The chart's patches as light (`rawchart.REFERENCE_LIGHT`).
cv::Vec3d reference(int n) {
    return {REFERENCE_LIGHT[n][0], REFERENCE_LIGHT[n][1], REFERENCE_LIGHT[n][2]};
}

// `rawchart.off`: how far each patch's light (true light) is from its colour.
std::vector<double> off(const std::vector<cv::Vec3d>& light) {
    std::vector<double> out(24);
    for (int n = 0; n < 24; n++) {
        cv::Vec3d c;
        for (int k = 0; k < 3; k++) c[k] = std::min(std::max(light[n][k], 0.0), 1.0);
        // (What sRGB cannot show of a patch is not counted against it.)
        cv::Vec3d r = reference(n);
        for (int k = 0; k < 3; k++) r[k] = std::min(std::max(r[k], 0.0), 1.0);
        out[n] = cv::norm(oklab(c) - oklab(r));
    }
    return out;
}

double median(std::vector<double> v) {
    // As NumPy: the middle one, or the mean of the two in the middle.
    std::sort(v.begin(), v.end());
    size_t n = v.size();
    return n % 2 ? v[n / 2] : (v[n / 2 - 1] + v[n / 2]) / 2;
}

std::vector<cv::Vec3d> times(const std::vector<cv::Vec3d>& patches, const cv::Matx34d& m) {
    std::vector<cv::Vec3d> out(patches.size());
    for (size_t n = 0; n < patches.size(); n++) {
        const auto& p = patches[n];
        for (int i = 0; i < 3; i++) out[n][i] = m(i, 0) * p[0] + m(i, 1) * p[1] + m(i, 2) * p[2] + m(i, 3);
    }
    return out;
}

// `rawchart.patches_of`: the middle value of each patch's cell.
bool patches_of(const cv::Mat& small, const std::vector<cv::Point2f>& corners, std::vector<cv::Vec3d>& found) {
    if (corners.size() != 96) return false;
    found.assign(24, cv::Vec3d());
    for (int n = 0; n < 24; n++) {
        double lx = 1e18, ly = 1e18, hx = -1e18, hy = -1e18;
        std::vector<cv::Point> poly;
        for (int k = 0; k < 4; k++) {
            const auto& p = corners[n * 4 + k];
            lx = std::min(lx, double(p.x)), ly = std::min(ly, double(p.y));
            hx = std::max(hx, double(p.x)), hy = std::max(hy, double(p.y));
        }
        int x0 = std::max(int(std::floor(lx)), 0), y0 = std::max(int(std::floor(ly)), 0);
        int x1 = std::min(int(std::ceil(hx)) + 1, small.cols), y1 = std::min(int(std::ceil(hy)) + 1, small.rows);
        if (x1 - x0 < 3 || y1 - y0 < 3) return false;
        for (int k = 0; k < 4; k++) {
            const auto& p = corners[n * 4 + k];
            poly.emplace_back(int(std::nearbyint(p.x - x0)), int(std::nearbyint(p.y - y0)));
        }
        cv::Mat inside = cv::Mat::zeros(y1 - y0, x1 - x0, CV_8U);
        cv::fillConvexPoly(inside, poly, 1);
        std::vector<double> ch[3];
        for (int y = y0; y < y1; y++) {
            const auto* row = small.ptr<cv::Vec3f>(y);
            const auto* in = inside.ptr<uint8_t>(y - y0);
            for (int x = x0; x < x1; x++)
                if (in[x - x0])
                    for (int k = 0; k < 3; k++) ch[k].push_back(row[x][k]);
        }
        if (ch[0].size() < 9) return false;
        for (int k = 0; k < 3; k++) found[n][k] = median(ch[k]);
    }
    return true;
}

}  // namespace

bool fit_raw(const std::vector<cv::Vec3d>& measured, double top, cv::Matx34d& matrix, double& left, int& used) {
    double greys[6];
    for (int i = 0; i < 6; i++) greys[i] = (measured[18 + i][0] + measured[18 + i][1] + measured[18 + i][2]) / 3;
    for (int i = 1; i < 6; i++)
        if (!(greys[i] - greys[i - 1] < 0)) return false;
    if (greys[5] <= 0) return false;
    std::vector<bool> told(24), kept(24);
    for (int n = 0; n < 24; n++) {
        const auto& m = measured[n];
        bool under = m[0] < CLIPPED * top && m[1] < CLIPPED * top && m[2] < CLIPPED * top;
        told[n] = under && (m[0] > 0 || m[1] > 0 || m[2] > 0);
    }
    kept = told;
    matrix = cv::Matx34d::eye();
    // `rawchart.fit`: three colours and the lens's veil, each patch as one
    // over the root of how light it is (`WEIGHED_LEAST`).
    double weight[24];
    for (int n = 0; n < 24; n++) {
        cv::Vec3d want = reference(n);
        double seen = LUMA[0] * want[0] + LUMA[1] * want[1] + LUMA[2] * want[2];
        weight[n] = 1 / std::sqrt(std::max(seen, WEIGHED_LEAST));
    }
    for (int pass = 0; pass < 2; pass++) {
        int count = int(std::count(kept.begin(), kept.end(), true));
        if (count < PATCHES_LEAST) return false;
        cv::Mat a(count, 4, CV_64F), b(count, 3, CV_64F);
        for (int n = 0, r = 0; n < 24; n++)
            if (kept[n]) {
                cv::Vec3d want = reference(n);
                for (int k = 0; k < 3; k++)
                    a.at<double>(r, k) = measured[n][k] * weight[n], b.at<double>(r, k) = want[k] * weight[n];
                a.at<double>(r, 3) = weight[n];
                r++;
            }
        cv::Mat solved;
        cv::solve(a, b, solved, cv::DECOMP_SVD);
        for (int i = 0; i < 3; i++)
            for (int j = 0; j < 4; j++) matrix(i, j) = solved.at<double>(j, i);
        auto far = off(times(measured, matrix));
        std::vector<double> amongst;
        for (int n = 0; n < 24; n++)
            if (told[n]) amongst.push_back(far[n]);
        double limit = std::max(OUTLIER * median(amongst), OUTLYING);
        std::vector<bool> again(24);
        for (int n = 0; n < 24; n++) again[n] = told[n] && far[n] <= limit;
        if (again == kept) break;
        kept = again;
    }
    auto far = off(times(measured, matrix));
    double sum = 0;
    used = 0;
    for (int n = 0; n < 24; n++)
        if (kept[n]) sum += far[n], used++;
    left = sum / std::max(used, 1);
    return true;
}

RawChart find_raw(const cv::Mat& light) { return find_raw(light, LEFT_MOST); }

RawChart find_raw(const cv::Mat& light, double most_off) {
    if (light.type() != CV_32FC3) throw std::runtime_error("raw: the light is not rows × columns × 3 floats");
    RawChart best;
    cv::Mat small = light;
    double scale = std::min(1.0, double(SEEN_SIDE) / std::max(light.rows, light.cols));
    if (scale < 1)
        cv::resize(light, small, cv::Size(int(std::nearbyint(light.cols * scale)), int(std::nearbyint(light.rows * scale))),
                   0, 0, cv::INTER_AREA);
    // How light the picture looked for in is made: `rawchart.seen`.
    std::vector<float> most(size_t(small.rows) * small.cols);
    float top = 0;
    for (int y = 0, i = 0; y < small.rows; y++) {
        const auto* p = small.ptr<cv::Vec3f>(y);
        for (int x = 0; x < small.cols; x++, i++) {
            most[i] = std::max(std::max(p[x][0], p[x][1]), p[x][2]);
            top = std::max(top, most[i]);
        }
    }
    std::vector<float> sorted = most;
    double at = SEEN_SHARE / 100.0 * double(sorted.size() - 1);
    size_t lo = size_t(std::floor(at)), hi = std::min(lo + 1, sorted.size() - 1);
    std::nth_element(sorted.begin(), sorted.begin() + lo, sorted.end());
    double low = sorted[lo];
    std::nth_element(sorted.begin(), sorted.begin() + hi, sorted.end());
    double share = low + (double(sorted[hi]) - low) * (at - double(lo));
    double gain = SEEN_TOP / std::max(share, 1e-12);
    cv::Mat picture(small.size(), CV_8UC3);
    for (int y = 0; y < small.rows; y++) {
        const auto* p = small.ptr<cv::Vec3f>(y);
        auto* o = picture.ptr<cv::Vec3b>(y);
        // BGR, as the detector takes it.
        for (int x = 0; x < small.cols; x++)
            for (int k = 0; k < 3; k++) o[x][2 - k] = byte(coded(std::min(std::max(p[x][k] * gain, 0.0), 1.0)));
    }
    auto detector = cv::mcc::CCheckerDetector::create();
    detector->setColorChartType(cv::mcc::MCC24);
    try {
        if (!detector->process(picture, CANDIDATES)) return best;
    } catch (const cv::Exception&) {
        return best;
    }
    for (const auto& one : detector->getListColorChecker()) {
        std::vector<cv::Vec3d> patches;
        if (!patches_of(small, one->getColorCharts(), patches)) continue;
        auto box = one->getBox();
        std::vector<cv::Vec3d> turned(patches.rbegin(), patches.rend());
        for (const auto* measured : {&patches, &turned}) {
            cv::Matx34d matrix;
            double left;
            int used;
            if (!fit_raw(*measured, top, matrix, left, used)) continue;
            if (left <= most_off && (!best.found || left < best.left)) {
                best.found = true;
                best.left = left;
                best.used = used;
                best.matrix = matrix;
                for (int k = 0; k < 4 && k < int(box.size()); k++)
                    best.corners[k] = {box[k].x / double(small.cols), box[k].y / double(small.rows)};
            }
        }
    }
    return best;
}

namespace {

// `rawchart.within`, of one colour.
void within(float c[3]) {
    double seen = std::min(std::max(LUMA[0] * c[0] + LUMA[1] * c[1] + LUMA[2] * c[2], 0.0), 1.0);
    double most = std::max(std::max(c[0], c[1]), c[2]), least = std::min(std::min(c[0], c[1]), c[2]);
    double over = most > 1 ? (most - 1) / std::max(most - seen, 1e-6) : 0.0;
    double under = least < 0 ? -least / std::max(seen - least, 1e-6) : 0.0;
    double towards = std::min(std::max(std::max(over, under), 0.0), 1.0);
    for (int k = 0; k < 3; k++) c[k] = float(std::min(std::max(c[k] + towards * (seen - c[k]), 0.0), 1.0));
}

struct Codes {
    float linear[256];
    Codes() {
        for (int v = 0; v < 256; v++) linear[v] = float(linear8(v));
    }
};

const Codes& codes() {
    static const Codes c;
    return c;
}

}  // namespace

void true_raw(const cv::Mat& light, const cv::Matx34d& m, cv::Mat& into) {
    if (light.type() != CV_32FC3 && light.type() != CV_32FC4)
        throw std::runtime_error("raw: the light is not rows × columns × 3 or 4 floats");
    into.create(light.size(), CV_8UC3);
    const int step = light.channels();
    cv::parallel_for_(cv::Range(0, light.rows), [&](const cv::Range& rows) {
        for (int y = rows.start; y < rows.end; y++) {
            const float* p = light.ptr<float>(y);
            auto* o = into.ptr<cv::Vec3b>(y);
            for (int x = 0; x < light.cols; x++, p += step) {
                float c[3];
                for (int i = 0; i < 3; i++) c[i] = float(m(i, 0) * p[0] + m(i, 1) * p[1] + m(i, 2) * p[2] + m(i, 3));
                within(c);
                for (int i = 0; i < 3; i++) o[x][i] = byte(coded(c[i]));
            }
        }
    });
}

void bright(cv::Mat& photo, double at) {
    if (photo.type() != CV_8UC3) throw std::runtime_error("bright: the photograph is not rows × columns × 3 of 8 bits");
    at = std::min(std::max(at, -1.0), 1.0);
    // `brightness.curve`: through each grey from where the chart has it towards where the phone does
    // (above 0) or towards the deeper dark tones' (below).
    const auto& towards = at >= 0 ? PHONE_GREYS : DEEP_GREYS;
    const double far = std::abs(at);
    double from[8], to[8];
    from[0] = to[0] = 0;
    for (int i = 0; i < 6; i++) {
        from[i + 1] = CHART_GREYS[5 - i];
        to[i + 1] = CHART_GREYS[5 - i] + (towards[5 - i] - CHART_GREYS[5 - i]) * far;
    }
    from[7] = to[7] = 255;
    std::vector<float> table(4096);
    for (int i = 0; i < 4096; i++) {
        double c = coded(i / 4095.0);
        int k = 0;
        while (k < 6 && c > from[k + 1]) k++;
        double t = from[k + 1] > from[k] ? (c - from[k]) / (from[k + 1] - from[k]) : 0;
        table[i] = float(linear8(to[k] + (to[k + 1] - to[k]) * t));
    }
    const auto& lin = codes().linear;
    cv::parallel_for_(cv::Range(0, photo.rows), [&](const cv::Range& rows) {
        for (int y = rows.start; y < rows.end; y++) {
            auto* p = photo.ptr<cv::Vec3b>(y);
            for (int x = 0; x < photo.cols; x++) {
                float c[3] = {lin[p[x][0]], lin[p[x][1]], lin[p[x][2]]};
                float seen = float(LUMA[0]) * c[0] + float(LUMA[1]) * c[1] + float(LUMA[2]) * c[2];
                float where = std::min(std::max(seen, 0.f), 1.f) * 4095.f;
                int low = int(std::floor(where)), high = std::min(low + 1, 4095);
                float wanted = table[low] + (table[high] - table[low]) * (where - float(low));
                float gain = seen > 1e-6f ? wanted / std::max(seen, 1e-6f) : 1.f;
                for (int k = 0; k < 3; k++) c[k] *= gain;
                within(c);
                for (int k = 0; k < 3; k++) p[x][k] = byte(coded(c[k]));
            }
        }
    });
}

std::vector<float> learn(const cv::Mat& picture, const cv::Mat& truth) {
    if (picture.type() != CV_8UC3 || truth.type() != CV_8UC3 || picture.size() != truth.size())
        throw std::runtime_error("learn: two pictures of 8 bits and one size are wanted");
    const int step = std::max(1, int(std::ceil(double(std::max(picture.rows, picture.cols)) / LEARNT_SIDE)));
    const auto& lin = codes().linear;
    // The whole picture's way (`rawchart.learn`): true light from the picture's light and one.
    cv::Mat ata = cv::Mat::zeros(4, 4, CV_64F), atb = cv::Mat::zeros(4, 3, CV_64F);
    for (int y = 0; y < picture.rows; y += step) {
        const auto* p = picture.ptr<cv::Vec3b>(y);
        const auto* t = truth.ptr<cv::Vec3b>(y);
        for (int x = 0; x < picture.cols; x += step) {
            double g[4] = {lin[p[x][0]], lin[p[x][1]], lin[p[x][2]], 1.0};
            double w[3] = {lin[t[x][0]], lin[t[x][1]], lin[t[x][2]]};
            for (int i = 0; i < 4; i++) {
                for (int j = 0; j < 4; j++) ata.at<double>(i, j) += g[i] * g[j];
                for (int j = 0; j < 3; j++) atb.at<double>(i, j) += g[i] * w[j];
            }
        }
    }
    cv::Mat whole;
    cv::solve(ata, atb, whole, cv::DECOMP_SVD);
    auto way = [&](double r, double g, double b, int c) {
        return r * whole.at<double>(0, c) + g * whole.at<double>(1, c) + b * whole.at<double>(2, c) +
               whole.at<double>(3, c);
    };
    const int cells = CELLS * CELLS * CELLS;
    std::vector<double> count(cells, 0), sums(size_t(cells) * 3, 0);
    for (int y = 0; y < picture.rows; y += step) {
        const auto* p = picture.ptr<cv::Vec3b>(y);
        const auto* t = truth.ptr<cv::Vec3b>(y);
        for (int x = 0; x < picture.cols; x += step) {
            int at[3];
            for (int k = 0; k < 3; k++) at[k] = int(std::nearbyint(p[x][k] * double(CELLS - 1) / 255));
            int cell = (at[0] * CELLS + at[1]) * CELLS + at[2];
            count[cell] += 1;
            for (int c = 0; c < 3; c++)
                sums[size_t(cell) * 3 + c] += lin[t[x][c]] - way(lin[p[x][0]], lin[p[x][1]], lin[p[x][2]], c);
        }
    }
    std::vector<float> table(size_t(cells) * 3);
    for (int r = 0; r < CELLS; r++)
        for (int g = 0; g < CELLS; g++)
            for (int b = 0; b < CELLS; b++) {
                int cell = (r * CELLS + g) * CELLS + b;
                double centre[3] = {linear8(r * 255.0 / (CELLS - 1)), linear8(g * 255.0 / (CELLS - 1)),
                                    linear8(b * 255.0 / (CELLS - 1))};
                for (int c = 0; c < 3; c++) {
                    double v = way(centre[0], centre[1], centre[2], c) + sums[size_t(cell) * 3 + c] / (count[cell] + HELD);
                    table[size_t(cell) * 3 + c] = float(std::min(std::max(v, 0.0), 1.0));
                }
            }
    return table;
}

void through(cv::Mat& photo, const std::vector<float>& table) {
    if (photo.type() != CV_8UC3) throw std::runtime_error("through: the photograph is not rows × columns × 3 of 8 bits");
    if (table.size() != size_t(CELLS) * CELLS * CELLS * 3) throw std::runtime_error("through: not a table");
    cv::parallel_for_(cv::Range(0, photo.rows), [&](const cv::Range& rows) {
        for (int y = rows.start; y < rows.end; y++) {
            auto* p = photo.ptr<cv::Vec3b>(y);
            for (int x = 0; x < photo.cols; x++) {
                int low[3];
                double frac[3];
                for (int k = 0; k < 3; k++) {
                    double at = p[x][k] * double(CELLS - 1) / 255;
                    low[k] = std::min(int(std::floor(at)), CELLS - 2);
                    frac[k] = at - low[k];
                }
                double light[3] = {0, 0, 0};
                for (int dr = 0; dr < 2; dr++)
                    for (int dg = 0; dg < 2; dg++)
                        for (int db = 0; db < 2; db++) {
                            double w = (dr ? frac[0] : 1 - frac[0]) * (dg ? frac[1] : 1 - frac[1]) *
                                       (db ? frac[2] : 1 - frac[2]);
                            size_t i = size_t(((low[0] + dr) * CELLS + low[1] + dg) * CELLS + low[2] + db) * 3;
                            for (int c = 0; c < 3; c++) light[c] += w * table[i + c];
                        }
                for (int c = 0; c < 3; c++) p[x][c] = byte(coded(light[c]));
            }
        }
    });
}

}  // namespace frame::scan
