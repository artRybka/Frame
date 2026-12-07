// The scan of three: reflections taken out of a photograph of a work by
// two more taken from the sides. One core for the phone and the server:
// `server/src/frame_server/imaging/reflections.py` is what it does and why
// (Mateusz 2026-11-19 00:12 UTC chose "Najpierw próba na iPhonie").
#pragma once

#include <opencv2/core.hpp>

#include <array>
#include <map>
#include <string>
#include <vector>

namespace frame::scan {

struct Merged {
    cv::Mat image;  // RGB, as the first photograph
    int used = 0;  // side photographs that could be laid over the first
    double removed = 0;  // the share of the first's light within the work taken off
    bool doubt = false;  // the photographs do not show one flat work in one light
    std::map<std::string, double> took;  // seconds each part took
    bool coloured = false;  // the side photographs' colours were brought to the first's by `same`
};

/// `first` (RGB, 8 bits) without the reflections `sides` do not share,
/// within `corners` (the work: top left, top right, bottom right, bottom
/// left, 0–1 across and down). `same`: a picture by the side
/// photographs' camera from where the first was taken (or none): their
/// colours are brought to the first's by it.
Merged merge(const cv::Mat& first, const std::vector<cv::Mat>& sides,
             const std::array<cv::Point2d, 4>& corners, bool anyway = false, const cv::Mat& same = cv::Mat());

/// A colour chart photographed beside the work, as the server read it:
/// the way from a photograph's 8 bits to the colours the chart gives it
/// (`imaging/colorchecker.py`, whose `tables` writes what `read` reads).
struct Chart {
    float curves[3][256];  // each channel's 8-bit values as true light
    float linear[256];  // each 8-bit value's own light
    float matrix[3][3];  // applied to the light the curves give
    bool top = false;  // the curves end below the photograph's top…
    double start[3] = {1, 1, 1};  // …from this light on, in each channel
    std::vector<uint8_t> lit;  // each true light (of 65536) as it is written

    static Chart read(const std::string& path);
};

/// `photo` (RGB, 8 bits) in the colours `chart` gives it, in place: the
/// server's `colorchecker.apply`.
void put(cv::Mat& photo, const Chart& chart);

/// How a lens bends what it draws, as the server says it
/// (`imaging/lens.py` `Bend`): the one measured term `k1` about the
/// photograph's middle, or the camera's own `table` (the share at radii
/// evenly from the lens's middle, `centre` 0–1 across and down the
/// photograph, to the photograph's farthest corner from it).
struct Bend {
    double k1 = 0;
    std::vector<double> table;
    double centre[2] = {0.5, 0.5};
};

/// `photo` (8 bits) as a lens without `bend` would have drawn it, the
/// same size and middle: the server's `lens.straight`.
void straight(cv::Mat& photo, const Bend& bend);

/// Where `points` (0–1 across and down a photograph `width` by `height`)
/// set on the photograph as taken are on it straightened (`lens.moved`);
/// `back`: set on it straightened, where they are on it as taken
/// (`lens.bent`).
std::vector<cv::Point2d> moved(const std::vector<cv::Point2d>& points, int width, int height, const Bend& bend,
                               bool back = false);

/// A colour chart read in the sensor's light (`imaging/rawchart.py`
/// `RawChart`): found, its corners (0–1 across and down), the matrix from
/// the sensor's light to true light, how far its patches are off once
/// put back and how many counted.
struct RawChart {
    bool found = false;
    std::array<cv::Point2d, 4> corners{};
    /// Three colours and the lens's veil (the fourth column).
    cv::Matx34d matrix = cv::Matx34d::eye();
    double left = 0;
    int used = 0;
};

/// The chart in `light` (the sensor's, RGB floats): `rawchart.find`.
RawChart find_raw(const cv::Mat& light);
/// The same with its patches no farther off than `most` once put back:
/// the camera's running picture has a tone curve the sensor's light has
/// not, and a chart in it is only to be known for one.
RawChart find_raw(const cv::Mat& light, double most);
/// `rawchart.fit` of the patches as measured (24, the chart's order).
bool fit_raw(const std::vector<cv::Vec3d>& measured, double top, cv::Matx34d& matrix, double& left, int& used);
/// `light` (RGB or RGBA floats) as true light by `matrix`, written in
/// sRGB 8 bits into `into`: `rawchart.true`, coded and rounded.
void true_raw(const cv::Mat& light, const cv::Matx34d& matrix, cv::Mat& into);
/// `photo` (8 bits, true colours) as light as `at` has it, in place:
/// `brightness.apply`.
void bright(cv::Mat& photo, double at);
/// `rawchart.learn` and `rawchart.through`: the way from the phone's
/// picture to the same in the chart's colours, and a picture put through it.
std::vector<float> learn(const cv::Mat& picture, const cv::Mat& truth);
void through(cv::Mat& photo, const std::vector<float>& table);

/// How the room's light goes across a photograph (`imaging/evenness.py`
/// `Field`): the log of light as a polynomial of the place (x and y from
/// -0.5 to 0.5: 1, x, y, x², x·y, y²), the logs of red and of blue over
/// green as planes, the place where nothing changes, how far the wall is
/// off the field, how many of the work's sides had a wall, and how many
/// times the light differs across the work.
struct Even {
    bool found = false;
    double light[6] = {0, 0, 0, 0, 0, 0};
    double red[3] = {0, 0, 0}, blue[3] = {0, 0, 0};
    double at[2] = {0.5, 0.5};
    double left = 0;
    int sides = 0;
    double spread = 1;
    bool border = false;  // told by the work's own plain border, not by the wall
    bool lamp = false;    // told by the phone's lamp, not by wall or border
};

/// `evenness.by_lamp`: the field in `picture` by the scan's pair, the
/// work from one place without the lamp (`room`) and with it (`lit`):
/// floats, one a place, the sensor's green, `lit` times `scale` at
/// `room`'s exposure; `focal` the pair's lens over its picture's diagonal.
Even lamp_even(const cv::Mat& room, const cv::Mat& lit, double scale, const cv::Mat& picture,
               const cv::Point2d work[4], const cv::Point2d* chart, double focal);

/// `evenness.find`: the field in `picture` (8 bits, sRGB) by the wall
/// about `work` (four corners, 0–1 across and down; `surround` its
/// frame's and `chart` a colour chart's, or null).
Even find_even(const cv::Mat& picture, const cv::Point2d work[4], const cv::Point2d* surround,
               const cv::Point2d* chart);
/// `evenness.apply`, in place.
void even(cv::Mat& photo, const Even& field);

/// `glints.length`: how long a line is for a work whose longer side is
/// `pixels` in the photograph and `millimetres` on the wall (0: unknown).
int glint_length(double pixels, double millimetres);
/// `glints.apply`, in place: the sparks of a canvas's weave taken out of
/// `photo` (8 bits, sRGB) within `work`'s corners (null: all of it).
void glints(cv::Mat& photo, const cv::Point2d* work, int length);

}  // namespace frame::scan
