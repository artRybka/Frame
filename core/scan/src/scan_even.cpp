// The room's light taken out of a photograph of a work, told by the wall
// around it: `imaging/evenness.py` is what this does and why (Mateusz
// 2026-12-05 17:21 UTC, shown the trial on his forest: "Próba którą
// pokazałeś wygląda super"). Checked against it with tools/even.py.
#include "scan.hpp"

#include "constants.hpp"

#include <opencv2/core/utility.hpp>
#include <opencv2/features.hpp>
#include <opencv2/geometry.hpp>
#include <opencv2/imgproc.hpp>

#include <algorithm>
#include <cmath>
#include <limits>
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

// The places a field is told by: where they are, their light and the
// logs of its red and blue over green.
struct Places {
    std::vector<int> xs, ys;
    std::vector<cv::Vec3d> there;
    std::vector<double> red, blue;

    size_t size() const { return xs.size(); }
    void add(int x, int y, const cv::Vec3d& c) {
        xs.push_back(x), ys.push_back(y), there.push_back(c);
        red.push_back(std::log(c[0] / c[1])), blue.push_back(std::log(c[2] / c[1]));
    }
};

// What the places tell (`evenness._told`).
struct Told {
    bool found = false;
    double field[6] = {0, 0, 0, 0, 0, 0};
    std::vector<double> red, blue;
    double left = 0;
    int sides = 0;
};

Told told_by(const Places& places, int rows, int columns, const std::vector<int>& terms, double most) {
    Told out;
    const size_t kept = places.size();
    std::vector<std::array<double, 6>> all(kept);
    std::vector<double> wanted(kept);
    for (size_t i = 0; i < kept; i++) {
        double x = (places.xs[i] + 0.5) / columns - 0.5, y = (places.ys[i] + 0.5) / rows - 0.5;
        all[i] = {1.0, x, y, x * x, x * y, y * y};
        const cv::Vec3d& c = places.there[i];
        wanted[i] = std::log(c[0] * LUMA[0] + c[1] * LUMA[1] + c[2] * LUMA[2]);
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
    if (error > most) return out;
    for (size_t t = 0; t < terms.size(); t++) out.field[terms[t]] = answer[t];
    const std::vector<int> flat = {0, 1, 2};
    out.red = solved(all, flat, places.red, weight), out.blue = solved(all, flat, places.blue, weight);
    for (int k = 1; k < 3; k++) {
        out.red[k] = std::min(std::max(out.red[k], -TINT_MOST), TINT_MOST);
        out.blue[k] = std::min(std::max(out.blue[k], -TINT_MOST), TINT_MOST);
    }
    out.left = error;
    out.found = true;
    return out;
}

// A place of the small picture in linear light, and whether anything can
// be told by it (`usable` in `evenness.find`).
// The small picture is of 8 bits (sRGB) or the light itself (floats,
// `evenness.by_light`: nothing is past a picture's white there, `top`).
struct Light {
    const cv::Mat& small;
    const bool bytes;
    const double top;
    double lin[256];

    explicit Light(const cv::Mat& picture)
        : small(picture), bytes(picture.type() == CV_8UC3),
          top(bytes ? TOP : std::numeric_limits<double>::infinity()) {
        for (int v = 0; v < 256; v++) lin[v] = linear8(v);
    }
    cv::Vec3d at(int x, int y) const {
        if (!bytes) {
            const cv::Vec3f& p = small.at<cv::Vec3f>(y, x);
            return cv::Vec3d(p[0], p[1], p[2]);
        }
        const cv::Vec3b& p = small.at<cv::Vec3b>(y, x);
        return cv::Vec3d(lin[p[0]], lin[p[1]], lin[p[2]]);
    }
    static double seen(const cv::Vec3d& c) { return c[0] * LUMA[0] + c[1] * LUMA[1] + c[2] * LUMA[2]; }
    bool usable(const cv::Vec3d& c) const {
        double most = std::max(std::max(c[0], c[1]), c[2]), least = std::min(std::min(c[0], c[1]), c[2]);
        return seen(c) > DARK && most < top && least > 0;
    }
};

void bounds(const cv::Point2d quad[4], double& x0, double& y0, double& x1, double& y1) {
    x0 = x1 = quad[0].x, y0 = y1 = quad[0].y;
    for (int k = 1; k < 4; k++) {
        x0 = std::min(x0, quad[k].x), x1 = std::max(x1, quad[k].x);
        y0 = std::min(y0, quad[k].y), y1 = std::max(y1, quad[k].y);
    }
}

// `evenness._by_wall`: the field by the wall about `outer`.
Told by_wall(const Light& light, const cv::Point2d outer[4], const cv::Point2d* charted) {
    const cv::Mat& small = light.small;
    const int rows = small.rows, columns = small.cols;
    cv::Mat far = inside(outer, RING_FAR, small.size()), near = inside(outer, RING_NEAR, small.size());
    cv::Mat about = charted ? inside(charted, CHART_ABOUT, small.size()) : cv::Mat();

    // The ring's places, a row after another.
    Places ring;
    for (int y = 0; y < rows; y++) {
        const uchar *f = far.ptr<uchar>(y), *n = near.ptr<uchar>(y), *a = charted ? about.ptr<uchar>(y) : nullptr;
        for (int x = 0; x < columns; x++) {
            if (!f[x] || n[x] || (a && a[x])) continue;
            cv::Vec3d c = light.at(x, y);
            if (light.usable(c)) ring.add(x, y, c);
        }
    }
    if (int(ring.size()) < 4 * SIDE_FEW) return Told();
    const double red_mid = median(ring.red), blue_mid = median(ring.blue);
    Places own;
    for (size_t i = 0; i < ring.size(); i++)
        if (std::abs(ring.red[i] - red_mid) < TINT && std::abs(ring.blue[i] - blue_mid) < TINT)
            own.add(ring.xs[i], ring.ys[i], ring.there[i]);

    // Which sides of the work the wall shows on.
    double x0, y0, x1, y1;
    bounds(outer, x0, y0, x1, y1);
    int count[4] = {0, 0, 0, 0};
    for (size_t i = 0; i < own.size(); i++) {
        bool beside = own.ys[i] >= y0 && own.ys[i] <= y1, over = own.xs[i] >= x0 && own.xs[i] <= x1;
        if (beside && own.xs[i] < x0) count[0]++;
        if (beside && own.xs[i] > x1) count[1]++;
        if (over && own.ys[i] < y0) count[2]++;
        if (over && own.ys[i] > y1) count[3]++;
    }
    const bool left = count[0] >= SIDE_FEW, right = count[1] >= SIDE_FEW, above = count[2] >= SIDE_FEW,
               below = count[3] >= SIDE_FEW;
    const int sides = int(left) + int(right) + int(above) + int(below);
    // `evenness._terms`.
    if (sides < SIDES_LEAST) return Told();
    std::vector<int> terms = {0, 1, 2};
    if (sides >= 3) terms = {0, 1, 2, 3, 4, 5};
    else if (left && right) terms = {0, 1, 2, 5};
    else if (above && below) terms = {0, 1, 2, 3};
    Told told = told_by(own, rows, columns, terms, LEFT_MOST);
    told.sides = sides;
    return told;
}

// `evenness._by_band`: the field by the band `deeper` in than the first.
Told by_band(const Light& light, const cv::Point2d work[4], double deeper) {
    const cv::Mat& small = light.small;
    const int rows = small.rows, columns = small.cols;
    const double near = BORDER_NEAR + deeper, far = BORDER_FAR + deeper;
    cv::Mat outer = inside(work, -near, small.size()), within = inside(work, -far, small.size());
    cv::Point2d middle(0, 0), inner[4];
    for (int k = 0; k < 4; k++) middle += work[k];
    middle *= 0.25;
    for (int k = 0; k < 4; k++) inner[k] = middle + (work[k] - middle) * (1 + 2 * -far);
    double x0, y0, x1, y1;
    bounds(inner, x0, y0, x1, y1);

    // The band's places a row after another: which are any good, and
    // which of the four sides each lies on.
    std::vector<int> xs, ys;
    std::vector<cv::Vec3d> there;
    std::vector<char> good;
    std::vector<double> red, blue;
    for (int y = 0; y < rows; y++) {
        const uchar *o = outer.ptr<uchar>(y), *w = within.ptr<uchar>(y);
        for (int x = 0; x < columns; x++) {
            if (!o[x] || w[x]) continue;
            cv::Vec3d c = light.at(x, y);
            bool fine = light.usable(c) && Light::seen(c) >= BORDER_LIGHT;
            xs.push_back(x), ys.push_back(y), there.push_back(c), good.push_back(fine);
            if (fine) red.push_back(std::log(c[0] / c[1])), blue.push_back(std::log(c[2] / c[1]));
        }
    }
    if (int(xs.size()) < 4 * SIDE_FEW || red.empty()) return Told();
    const double red_mid = median(red), blue_mid = median(blue);
    int all[4] = {0, 0, 0, 0}, count[4] = {0, 0, 0, 0};
    std::vector<char> its(xs.size());
    for (size_t i = 0; i < xs.size(); i++) {
        const bool side[4] = {xs[i] < x0, xs[i] > x1, ys[i] < y0, ys[i] > y1};
        const cv::Vec3d& c = there[i];
        its[i] = good[i] && std::abs(std::log(c[0] / c[1]) - red_mid) < TINT &&
                 std::abs(std::log(c[2] / c[1]) - blue_mid) < TINT;
        for (int k = 0; k < 4; k++) all[k] += side[k], count[k] += side[k] && its[i];
    }
    // A side with no plain border tells nothing; no more of them than so many.
    bool gone[4];
    int missing = 0;
    for (int k = 0; k < 4; k++) {
        gone[k] = count[k] < SIDE_FEW || count[k] < BORDER_SHARE * all[k];
        missing += gone[k];
    }
    if (missing > BORDER_MISSING) return Told();
    Places own;
    for (size_t i = 0; i < xs.size(); i++) {
        if (!its[i]) continue;
        const bool side[4] = {xs[i] < x0, xs[i] > x1, ys[i] < y0, ys[i] > y1};
        bool left_out = false;
        for (int k = 0; k < 4; k++) left_out = left_out || (side[k] && gone[k]);
        if (!left_out) own.add(xs[i], ys[i], there[i]);
    }
    Told told = told_by(own, rows, columns, {0, 1, 2, 3, 4, 5}, BORDER_LEFT);
    told.sides = 4 - missing;
    return told;
}

// `evenness._by_border`: the field by the work's own plain border, looked
// for further in where the band at its edge is none.
Told by_border(const Light& light, const cv::Point2d work[4]) {
    for (int step = 0; step < BORDER_STEPS; step++) {
        Told told = by_band(light, work, step * BORDER_STEP);
        if (told.found) return told;
    }
    return Told();
}

// `evenness._within`: `place` where it lies within `quad`, else where the
// way to it from the quad's middle leaves the quad.
cv::Point2d within(const cv::Point2d quad[4], cv::Point2d place) {
    cv::Point2d middle(0, 0);
    for (int k = 0; k < 4; k++) middle += quad[k] * 0.25;
    cv::Point2d way = place - middle;
    double reach = 1.0;
    for (int k = 0; k < 4; k++) {
        const cv::Point2d &a = quad[k], edge = quad[(k + 1) % 4] - quad[k];
        double across = way.x * edge.y - way.y * edge.x;
        if (std::abs(across) < 1e-12) continue;
        double t = ((a.x - middle.x) * edge.y - (a.y - middle.y) * edge.x) / across;
        if (t > 0 && t < reach) reach = t;
    }
    return middle + way * reach;
}

// `evenness._small`: no longer than `side`.
cv::Mat smaller(const cv::Mat& picture, int side) {
    double scale = std::min(1.0, double(side) / std::max(picture.rows, picture.cols));
    if (scale >= 1) return picture;
    cv::Size size(std::max(1, int(std::nearbyint(picture.cols * scale))),
                  std::max(1, int(std::nearbyint(picture.rows * scale))));
    cv::Mat out;
    cv::resize(picture, out, size, 0, 0, cv::INTER_AREA);
    return out;
}

// `evenness._seen`: linear light (floats, one a place) as a grey picture
// marks are found in.
cv::Mat seen_grey(const cv::Mat& light) {
    std::vector<double> all;
    all.reserve(size_t(light.total()));
    for (int y = 0; y < light.rows; y++) {
        const float* row = light.ptr<float>(y);
        for (int x = 0; x < light.cols; x++) all.push_back(row[x]);
    }
    const double middle = median(all), by = middle > 0 ? 0.2 / middle : 1.0;
    cv::Mat out(light.size(), CV_8U);
    for (int y = 0; y < light.rows; y++) {
        const float* row = light.ptr<float>(y);
        uint8_t* to = out.ptr<uint8_t>(y);
        for (int x = 0; x < light.cols; x++) to[x] = byte(coded(double(row[x]) * by));
    }
    return out;
}

// `evenness._laid`: how `theirs` lies on `ours` (grey pictures); false
// where too few marks hold it.
bool laid(const cv::Mat& theirs, const cv::Mat& ours, cv::Matx33d& found) {
    auto sift = cv::SIFT::create(8000, 3, 0.02);
    std::vector<cv::KeyPoint> k1, k2;
    cv::Mat d1, d2;
    sift->detectAndCompute(theirs, cv::noArray(), k1, d1);
    sift->detectAndCompute(ours, cv::noArray(), k2, d2);
    if (d1.empty() || d2.empty() || int(k1.size()) < LAMP_MARKS || int(k2.size()) < LAMP_MARKS) return false;
    std::vector<std::vector<cv::DMatch>> pairs;
    cv::BFMatcher(cv::NORM_L2).knnMatch(d1, d2, pairs, 2);
    std::vector<cv::Point2f> src, dst;
    for (const auto& p : pairs)
        if (p.size() == 2 && p[0].distance < 0.8 * p[1].distance) {
            src.push_back(k1[p[0].queryIdx].pt);
            dst.push_back(k2[p[0].trainIdx].pt);
        }
    if (int(src.size()) < LAMP_MARKS) return false;
    cv::Mat held;
    cv::Mat homography = cv::findHomography(src, dst, cv::USAC_MAGSAC, 2.0, held);
    if (homography.empty() || held.empty() || cv::countNonZero(held) < LAMP_MARKS) return false;
    homography.convertTo(homography, CV_64F);
    found = cv::Matx33d(homography.ptr<double>());
    return true;
}

}  // namespace

Even lamp_even(const cv::Mat& room, const cv::Mat& lit, double scale, const cv::Mat& picture,
               const cv::Point2d work[4], const cv::Point2d* chart, double focal) {
    if (room.type() != CV_32F || lit.type() != CV_32F)
        throw std::runtime_error("even: the pair is not rows × columns of floats");
    if (picture.type() != CV_8UC3) throw std::runtime_error("even: the photograph is not rows × columns × 3 of 8 bits");
    Even none;
    if (room.size() != lit.size() || scale <= 0 || focal <= 0) return none;
    const cv::Mat bare = smaller(room, LAMP_SIDE), lamp = smaller(lit, LAMP_SIDE), front = smaller(picture, LAMP_SIDE);
    const int rows = bare.rows, columns = bare.cols, prow = front.rows, pcolumn = front.cols;
    const cv::Mat seen = seen_grey(bare);
    cv::Mat grey;
    cv::cvtColor(front, grey, cv::COLOR_RGB2GRAY);
    cv::Matx33d on_room, on_picture;
    if (!laid(seen_grey(lamp), seen, on_room) || !laid(seen, grey, on_picture)) return none;

    // The work in the pair's picture, and the plane it lies in.
    std::vector<cv::Point2d> corners(4), there;
    for (int k = 0; k < 4; k++) corners[k] = cv::Point2d(work[k].x * pcolumn, work[k].y * prow);
    cv::perspectiveTransform(corners, there, on_picture.inv());
    const double across = (cv::norm(corners[1] - corners[0]) + cv::norm(corners[2] - corners[3])) / 2;
    const double down = (cv::norm(corners[3] - corners[0]) + cv::norm(corners[2] - corners[1])) / 2;
    if (across <= 0 || down <= 0) return none;
    const float shape = float(down / across);
    const cv::Point2f flat[4] = {{0, 0}, {1, 0}, {1, shape}, {0, shape}};
    cv::Point2f theirs[4];
    for (int k = 0; k < 4; k++) theirs[k] = cv::Point2f(float(there[k].x), float(there[k].y));
    cv::Mat plane_ = cv::getPerspectiveTransform(flat, theirs);
    plane_.convertTo(plane_, CV_64F);
    const double length = focal * std::hypot(double(columns), double(rows));
    const cv::Matx33d lens(length, 0, columns / 2.0, 0, length, rows / 2.0, 0, 0, 1);
    const cv::Matx33d unlens = lens.inv();
    const cv::Matx33d posed = unlens * cv::Matx33d(plane_.ptr<double>());
    const cv::Vec3d one(posed(0, 0), posed(1, 0), posed(2, 0)), two(posed(0, 1), posed(1, 1), posed(2, 1));
    const double first = cv::norm(one), second = cv::norm(two);
    if (std::min(first, second) <= 0 || std::abs(std::log(first / second)) > LAMP_SHAPE) return none;
    const double each = 2 / (first + second);
    cv::Vec3d normal = one.cross(two);
    normal /= cv::norm(normal);
    const cv::Vec3d origin = cv::Vec3d(posed(0, 2), posed(1, 2), posed(2, 2)) * each;

    // The lamp's picture on the room's, both as small as the wall is looked at.
    cv::Mat over;
    cv::warpPerspective(lamp, over, on_room, cv::Size(columns, rows), cv::INTER_LINEAR, cv::BORDER_CONSTANT,
                        cv::Scalar(-1.0));
    cv::Mat whole(rows, columns, CV_32F);
    for (int y = 0; y < rows; y++) {
        const float *o = over.ptr<float>(y), *r = bare.ptr<float>(y);
        float* w = whole.ptr<float>(y);
        for (int x = 0; x < columns; x++) w[x] = o[x] >= 0 && o[x] < float(TOP) && r[x] < float(TOP) ? 1.f : 0.f;
    }
    const double small = std::min(1.0, double(SIDE) / std::max(rows, columns));
    const cv::Size size(std::max(1, int(std::nearbyint(columns * small))), std::max(1, int(std::nearbyint(rows * small))));
    cv::Mat a, b, sure;
    cv::resize(bare, a, size, 0, 0, cv::INTER_AREA);
    cv::resize(over, b, size, 0, 0, cv::INTER_AREA);
    cv::resize(whole, sure, size, 0, 0, cv::INTER_AREA);
    cv::Point2d inner[4];
    for (int k = 0; k < 4; k++) inner[k] = there[k] * small;
    const cv::Mat in = inside(inner, -LAMP_IN, size);
    struct Place {
        int x, y;
        double room, alone;
    };
    std::vector<Place> lit_at;
    std::vector<double> adds;
    for (int y = 0; y < size.height; y++)
        for (int x = 0; x < size.width; x++) {
            const double room_ = a.at<float>(y, x), with = double(b.at<float>(y, x)) * scale;
            if (!in.at<uint8_t>(y, x) || !(sure.at<float>(y, x) > 0.999f) || !(room_ > 0)) continue;
            lit_at.push_back({x, y, room_, with - room_});
            adds.push_back((with - room_) / room_);
        }
    if (int(lit_at.size()) < LAMP_FEW || median(adds) < LAMP_LEAST) return none;
    lit_at.erase(std::remove_if(lit_at.begin(), lit_at.end(),
                                [](const Place& p) { return !(p.alone > LAMP_HERE * p.room); }),
                 lit_at.end());
    if (int(lit_at.size()) < LAMP_FEW) return none;

    // Each place's way from the lens and the slant the lamp meets it at,
    // and where it lies in the photograph.
    const size_t kept = lit_at.size();
    std::vector<std::array<double, 6>> all(kept);
    std::vector<double> wanted(kept);
    std::vector<cv::Point2d> places(kept), at_picture;
    for (size_t i = 0; i < kept; i++) {
        const cv::Point2d p((lit_at[i].x + 0.5) / small, (lit_at[i].y + 0.5) / small);
        places[i] = p;
        cv::Vec3d ray = unlens * cv::Vec3d(p.x, p.y, 1);
        ray /= cv::norm(ray);
        const double facing = normal.dot(ray), slant = std::abs(facing), way = normal.dot(origin) / facing;
        if (!(slant > 0) || !(way > 0)) return none;
        wanted[i] = std::log(lit_at[i].room) - std::log(lit_at[i].alone) + std::log(slant) - 2 * std::log(way);
    }
    cv::perspectiveTransform(places, at_picture, on_picture);
    for (size_t i = 0; i < kept; i++) {
        const double x = at_picture[i].x / pcolumn - 0.5, y = at_picture[i].y / prow - 0.5;
        all[i] = {1.0, x, y, x * x, x * y, y * y};
    }
    // A plane and no more (`evenness._fitted`).
    const std::vector<int> terms = {0, 1, 2};
    std::vector<double> weight(kept, 1.0), answer, off(kept);
    double error = ERROR_LEAST;
    for (int round = 0; round < ROUNDS; round++) {
        answer = solved(all, terms, wanted, weight);
        for (size_t i = 0; i < kept; i++)
            off[i] = std::abs(wanted[i] - (answer[0] + all[i][1] * answer[1] + all[i][2] * answer[2]));
        error = std::max(1.4826 * median(off), ERROR_LEAST);
        for (size_t i = 0; i < kept; i++) weight[i] = 1 / std::max(1.0, off[i] / (ODD * error));
    }
    if (error > LAMP_LEFT) return none;
    const double field[6] = {answer[0], answer[1], answer[2], 0, 0, 0};

    cv::Point2d middle(0, 0), at(0, 0);
    for (int k = 0; k < 4; k++) middle += work[k];
    middle *= 0.25;
    if (chart) {
        for (int k = 0; k < 4; k++) at += chart[k];
        at = within(work, at * 0.25);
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
    if (spread > SPREAD_MOST || spread < LAMP_WORTH) return none;

    Even found;
    found.found = true;
    for (int k = 0; k < 6; k++) found.light[k] = rounded(field[k], 1e6);
    found.at[0] = rounded(at.x, 1e5), found.at[1] = rounded(at.y, 1e5);
    found.left = rounded(error, 1e4);
    found.sides = 0;
    found.spread = rounded(spread, 1e3);
    found.lamp = true;
    return found;
}

namespace {

// `evenness._found`: the field in `picture` (8 bits, or the light itself
// in floats), a plain border of the work's own looked for where `mount`.
Even found_even(const cv::Mat& picture, const cv::Point2d work[4], const cv::Point2d* surround,
                const cv::Point2d* chart, bool mount) {
    Even none;
    double scale = std::min(1.0, double(SIDE) / std::max(picture.rows, picture.cols));
    cv::Mat small = picture;
    if (scale < 1) {
        cv::Size size(std::max(1, int(std::nearbyint(picture.cols * scale))),
                      std::max(1, int(std::nearbyint(picture.rows * scale))));
        cv::resize(picture, small, size, 0, 0, cv::INTER_AREA);
    }
    const int rows = small.rows, columns = small.cols;
    const Light light(small);

    cv::Point2d own[4], outer[4], charted[4];
    for (int k = 0; k < 4; k++) {
        const cv::Point2d& p = surround ? surround[k] : work[k];
        own[k] = cv::Point2d(work[k].x * columns, work[k].y * rows);
        outer[k] = cv::Point2d(p.x * columns, p.y * rows);
        if (chart) charted[k] = cv::Point2d(chart[k].x * columns, chart[k].y * rows);
    }
    Told told;
    if (mount) told = by_border(light, own);
    const bool border = told.found;
    if (!told.found) told = by_wall(light, outer, chart ? charted : nullptr);
    if (!told.found) return none;

    cv::Point2d middle(0, 0), at(0, 0);
    for (int k = 0; k < 4; k++) middle += work[k];
    middle *= 0.25;
    if (chart) {
        for (int k = 0; k < 4; k++) at += chart[k];
        at *= 0.25;
        if (border) at = within(work, at);
    } else {
        at = middle;
    }
    double low = 0, high = 0;
    for (int k = 0; k < 9; k++) {
        cv::Point2d p = k < 4 ? work[k] : k == 4 ? middle : (work[k - 5] + work[(k - 4) % 4]) * 0.5;
        double log = poly(told.field, p.x - 0.5, p.y - 0.5);
        low = k ? std::min(low, log) : log, high = k ? std::max(high, log) : log;
    }
    const double spread = std::exp(high - low);
    if (spread > SPREAD_MOST) return none;

    Even found;
    found.found = true;
    for (int k = 0; k < 6; k++) found.light[k] = rounded(told.field[k], 1e6);
    for (int k = 0; k < 3; k++) found.red[k] = rounded(told.red[k], 1e6), found.blue[k] = rounded(told.blue[k], 1e6);
    found.at[0] = rounded(at.x, 1e5), found.at[1] = rounded(at.y, 1e5);
    found.left = rounded(told.left, 1e4);
    found.sides = told.sides;
    found.spread = rounded(spread, 1e3);
    found.border = border;
    return found;
}

}  // namespace

Even find_even(const cv::Mat& picture, const cv::Point2d work[4], const cv::Point2d* surround,
               const cv::Point2d* chart) {
    if (picture.type() != CV_8UC3) throw std::runtime_error("even: the photograph is not rows × columns × 3 of 8 bits");
    return found_even(picture, work, surround, chart, true);
}

Even light_even(const cv::Mat& light, const cv::Point2d work[4], const cv::Point2d* surround,
                const cv::Point2d* chart) {
    if (light.type() != CV_32FC3) throw std::runtime_error("even: the light is not rows × columns × 3 floats");
    return found_even(light, work, surround, chart, false);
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
