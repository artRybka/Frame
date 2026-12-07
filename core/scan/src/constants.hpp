// Made by tools/constants.py from server/src/frame_server/imaging/reflections.py
// (and cut.py, crop_model.py, descreen.py, restorer.py, rawchart.py, brightness.py, evenness.py, glints.py): the numbers are set
// there (and told there why),
// never here.
#pragma once

#include <array>

namespace frame::scan {

inline constexpr double ALONE_ABOUT = 0.15;
inline constexpr double ALONE_FEW = 0.03;
inline constexpr int ALONE_FINE = 1024;
inline constexpr double ALONE_FROM = 0.0015;
inline constexpr double ALONE_FROM_OF = 0.015;
inline constexpr double ALONE_GRAIN = 0.005;
inline constexpr double ALONE_MOST = 0.9;
inline constexpr double ALONE_OFF = 0.003;
inline constexpr double ALONE_OFF_OF = 0.03;
inline constexpr std::array<double, 2> ALONE_ONE{0.15, 0.4};
inline constexpr double ALONE_PLAIN = 0.02;
inline constexpr double ALONE_PLAIN_OF = 0.15;
inline constexpr std::array<double, 3> ALONE_REACH{0.0015, 0.005, 0.015};
inline constexpr int ALONE_ROUNDS = 4;
inline constexpr double ALONE_SHADE = 0.03;
inline constexpr int ALONE_STEPS = 8;
inline constexpr double ALONE_SURE = 0.3;
inline constexpr std::array<double, 2> ALONE_THREE{0.4, 0.7};
inline constexpr int ALONE_WIDTH = 512;
inline constexpr double AROUND = 0.015;
inline constexpr int AT_A_TIME = 2;
inline constexpr double BALANCE = 0.12;
inline constexpr double BLOWN = 0.85;
inline constexpr int CELL = 4;
inline constexpr double COLOURED_APART = 0.03;
inline constexpr double COLOURED_BALANCE = 0.35;
inline constexpr double COLOURED_IN = 0.08;
inline constexpr double COLOURED_LEAST = 0.02;
inline constexpr double COLOURED_ODD = 3.0;
inline constexpr int EVEN_FEW = 50;
inline constexpr double EVEN_STRONG = 0.2;
inline constexpr int EVEN_WIDTH = 192;
inline constexpr double GLARE = 0.2;
inline constexpr std::array<double, 3> GLARE_ABOUT{0.03, 0.1, 0.4};
inline constexpr double GLARE_BLACK = 0.3;
inline constexpr double GLARE_COLOUR = 0.4;
inline constexpr double GLARE_DARK = 0.1;
inline constexpr double GLARE_DIFFER = 0.25;
inline constexpr double GLARE_FEATHER = 0.03;
inline constexpr double GLARE_LINES = 0.006;
inline constexpr double GLARE_NEAR = 0.006;
inline constexpr double GLARE_OUT = 0.006;
inline constexpr double GLARE_REACH = 0.01;
inline constexpr double GLARE_REACH_FAR = 0.1;
inline constexpr double GLARE_RIM = 0.012;
inline constexpr std::array<double, 2> GLARE_RIM_MORE{0.04, 0.1};
inline constexpr double GLARE_RIM_OVER = 0.003;
inline constexpr std::array<double, 2> GLARE_STEP{0.4, 0.045};
inline constexpr std::array<double, 2> GLARE_STRENGTH{0.4, 1.5};
inline constexpr double GRAIN_ABOUT = 0.006;
inline constexpr double GRAIN_FROM = 0.15;
inline constexpr double GRAIN_SURE = 0.4;
inline constexpr double HIDDEN = 0.06;
inline constexpr double HIDDEN_BESIDE = 0.01;
inline constexpr double HIDDEN_DARK = 0.15;
inline constexpr double HIDDEN_EASE = 0.04;
inline constexpr double HIDDEN_LIKE = 0.4;
inline constexpr double HIDDEN_MOST = 0.15;
inline constexpr double HIDDEN_SHOWN = 0.02;
inline constexpr int KEPT = 30;
inline constexpr double KEPT_EASE = 0.12;
inline constexpr std::array<double, 2> KEPT_EDGE{0.4, 0.8};
inline constexpr double KEPT_FIGURE = 0.05;
inline constexpr std::array<double, 2> KEPT_HELD{0.5, 0.9};
inline constexpr double KEPT_RIM = 0.04;
inline constexpr int LAYER_WIDTH = 256;
inline constexpr double LEAST = 0.01;
inline constexpr std::array<std::array<int, 2>, 4> LEVELS{{{8, 1500}, {4, 1000}, {2, 600}, {1, 300}}};
inline constexpr int MATCH_SIDE = 2400;
inline constexpr std::array<double, 2> MEND_ALL{0.2, 0.5};
inline constexpr std::array<double, 2> MEND_ALL_LIGHT{0.55, 0.8};
inline constexpr double MEND_COARSE = 0.025;
inline constexpr double MEND_DARK = 0.03;
inline constexpr std::array<double, 2> MEND_EDGE{0.06, 0.15};
inline constexpr double MEND_EDGE_ABOUT = 0.008;
inline constexpr double MEND_FAR = 0.045;
inline constexpr double MEND_FAR_SOFT = 0.02;
inline constexpr double MEND_FINE = 0.0018;
inline constexpr double MEND_FROM = 0.08;
inline constexpr double MEND_GROW = 0.008;
inline constexpr double MEND_NOISE = 0.02;
inline constexpr double MEND_OFF = 0.004;
inline constexpr std::array<double, 2> MEND_PLAIN{0.05, 0.15};
inline constexpr std::array<double, 4> MEND_REACH{0.008, 0.025, 0.08, 0.3};
inline constexpr std::array<double, 2> MEND_SHARP{0.06, 0.15};
inline constexpr double MEND_SHARP_ABOUT = 0.004;
inline constexpr double MEND_SOFT = 0.012;
inline constexpr double MEND_SURE = 0.5;
inline constexpr double MEND_TINT = 0.006;
inline constexpr double MEND_TO = 0.25;
inline constexpr int MIN_MATCHES = 40;
inline constexpr double MOST = 0.7;
inline constexpr double NOT_ONE = 0.085;
inline constexpr double NOT_ONE_EACH = 0.045;
inline constexpr double RIVAL = 0.25;
inline constexpr double RIVAL_FAR = 0.04;
inline constexpr int ROWS = 512;
inline constexpr std::array<double, 2> SETTLE_ABOUT{0.8, 3.0};
inline constexpr double SETTLE_FAR = 0.4;
inline constexpr std::array<double, 2> SETTLE_FINE{1.0, 0.005};
inline constexpr double SETTLE_MOST = 0.04;
inline constexpr std::array<double, 2> SETTLE_ODD{1.5, 0.5};
inline constexpr double SETTLE_SURE = 0.1;
inline constexpr std::array<int, 3> SETTLE_TILES{128, 128, 64};
inline constexpr double SPARE = 3.0;
inline constexpr std::array<double, 2> VEILED{0.1, 0.3};
inline constexpr double VEILED_FREE = 0.15;
inline constexpr double VEILED_GROW = 0.01;
inline constexpr std::array<double, 2> VEILED_HEAVY{0.5, 1.0};
inline constexpr double VEILED_HEAVY_GROW = 0.004;
inline constexpr double VEILED_MOST = 0.75;
inline constexpr std::array<double, 2> VEILED_PAINT{0.22, 0.32};
inline constexpr std::array<double, 2> VEILED_SHEEN{0.25, 0.5};
inline constexpr double VEILED_SHEEN_ABOUT = 0.02;
inline constexpr double VEILED_SOFT = 0.02;
inline constexpr std::array<double, 2> VEILED_STRONG{0.07, 0.12};
inline constexpr double VEIL_COST = 0.002;
inline constexpr double VEIL_MOST = 0.3;

}  // namespace frame::scan

namespace frame::crop {

inline constexpr double BAND = 0.012;
inline constexpr double FRAME_APART = 15.7;
inline constexpr double FRAME_CHROMA = 16.0;
inline constexpr int FRAME_EDGE = 5;
inline constexpr double HOLD = 0.004;
inline constexpr double INSET = 0.004;
inline constexpr double LEAST_KEPT = 0.15;
inline constexpr double LINE_SHARE = 0.6;
inline constexpr double MASK = 0.5;
inline constexpr double MOST_KEPT = 0.985;
inline constexpr double ON_LINE = 2.5;
inline constexpr double OUTER_SHARE = 0.5;
inline constexpr double PAINTING_SURE = 0.81;
inline constexpr int PHOTO_SIDE = 1024;
inline constexpr int PLATE = 3;
inline constexpr double PLATE_APART = 7.0;
inline constexpr double PLATE_BAND = 0.05;
inline constexpr double PLATE_BUSY = 0.1;
inline constexpr int PLATE_CELL = 24;
inline constexpr int PLATE_CELL_LEAST = 12;
inline constexpr double PLATE_DENSE = 0.6;
inline constexpr double PLATE_DRAWN = 0.14;
inline constexpr double PLATE_EDGE = 0.015;
inline constexpr double PLATE_EDGED = 0.6;
inline constexpr double PLATE_EDGE_DEPTH = 0.03;
inline constexpr double PLATE_FAINT = 3.0;
inline constexpr double PLATE_GAP = 0.15;
inline constexpr double PLATE_GRAIN = 2.5;
inline constexpr double PLATE_GRAIN_MOST = 4.0;
inline constexpr double PLATE_GROW = 0.012;
inline constexpr double PLATE_LEAST = 0.04;
inline constexpr double PLATE_LIGHT = 60.0;
inline constexpr int PLATE_LINE = 9;
inline constexpr double PLATE_LOOSE = 10.0;
inline constexpr double PLATE_LOOSE_GRAIN = 3.0;
inline constexpr double PLATE_MARGIN = 0.08;
inline constexpr double PLATE_NEAR = 0.1;
inline constexpr double PLATE_OVER = 0.15;
inline constexpr double PLATE_PART = 0.0002;
inline constexpr double PLATE_REACH = 0.18;
inline constexpr double PLATE_SAME = 0.85;
inline constexpr int PLATE_SIDE = 900;
inline constexpr double PLATE_SIDES = 20.0;
inline constexpr double PLATE_SPARSE = 0.6;
inline constexpr double PLATE_SPREAD = 7.412999999999999;
inline constexpr double PLATE_STRAY = 0.001;
inline constexpr double PLATE_THIN = 0.35;
inline constexpr double PLATE_TURN = 5.0;
inline constexpr double PLATE_TURN_GAIN = 0.98;
inline constexpr double PLATE_TURN_LEAST = 0.3;
inline constexpr double PLATE_WHOLE = 0.8;
inline constexpr int SAMPLES = 160;
inline constexpr int SIDE = 384;
inline constexpr int SNAP_SIDE = 1500;
inline constexpr double SQUARE = 16.0;
inline constexpr double STRENGTH = 25.0;
inline constexpr double SURE = 0.795;
inline constexpr double UPRIGHT = 3.0;
inline constexpr double WHOLE = 0.1;

}  // namespace frame::crop

namespace frame::restore {

inline constexpr int BACK = 2;
inline constexpr double BLOCKS = 0.006;
inline constexpr double BLOCKS_FROM = 1.04;
inline constexpr double BLOCKS_SPAN = 0.08;
inline constexpr int CLEARING = 2;
inline constexpr int CLEAR_HARMONICS = 3;
inline constexpr double CLEAR_NOTCH = 0.06;
inline constexpr double COARSEST = 12.0;
inline constexpr double COLOUR_SIGMA = 2.0;
inline constexpr double CORED = 3.0;
inline constexpr double DRAWN = 0.7;
inline constexpr double EDGE = 60.0;
inline constexpr int FEWEST = 4;
inline constexpr double FINEST = 2.2;
inline constexpr double FINISH = 0.15;
inline constexpr double FINISH_SIGMA = 1.2;
inline constexpr double GRAIN_SIGMA = 1.0;
inline constexpr int HARMONICS = 6;
inline constexpr double LAID_MATCH = 0.85;
inline constexpr double LAID_SHIFT = 0.06;
inline constexpr int LAID_SIDE = 800;
inline constexpr int LEFT_FEWEST = 2;
inline constexpr double LEFT_STANDS = 2.5;
inline constexpr int LONGEST = 2048;
inline constexpr int LOOKED = 1024;
inline constexpr int MOST = 16;
inline constexpr double NEAREST = 5.0;
inline constexpr double NOTCH = 0.15;
inline constexpr double PAD = 0.04;
inline constexpr int RINGS = 9;
inline constexpr double SKEW_FIXED = 0.005;
inline constexpr double SKEW_MAX = 0.04;
inline constexpr int SMALL = 1000;
inline constexpr double SOFT = 0.42;
inline constexpr double STANDS = 3.0;

}  // namespace frame::restore

namespace frame::raw {

inline constexpr int CANDIDATES = 3;
inline constexpr int CELLS = 17;
inline constexpr std::array<double, 6> CHART_GREYS{241.1, 201.9, 162.7, 120.8, 83.8, 49.7};
inline constexpr double CLIPPED = 0.98;
inline constexpr double DEFAULT = 0.0;
inline constexpr double HELD = 24.0;
inline constexpr int LEARNT_SIDE = 1024;
inline constexpr double LEFT_MOST = 0.05;
inline constexpr std::array<double, 3> LUMA{0.2126, 0.7152, 0.0722};
inline constexpr double OUTLIER = 3.0;
inline constexpr double OUTLYING = 0.025;
inline constexpr int PATCHES_LEAST = 16;
inline constexpr std::array<double, 6> PHONE_GREYS{247.0, 228.0, 198.0, 155.0, 107.0, 48.0};
inline constexpr std::array<std::array<double, 3>, 24> REFERENCE_LAB{{{37.54, 14.37, 14.92}, {64.66, 19.27, 17.5}, {49.32, -3.82, -22.54}, {43.46, -12.74, 22.72}, {54.94, 9.61, -24.79}, {70.48, -32.26, -0.37}, {62.73, 35.83, 56.5}, {39.43, 10.75, -45.17}, {50.57, 48.64, 16.67}, {30.1, 22.54, -20.87}, {71.77, -24.13, 58.19}, {71.51, 18.24, 67.37}, {28.37, 15.42, -49.8}, {54.38, -39.72, 32.27}, {42.43, 51.05, 28.62}, {81.8, 2.67, 80.41}, {50.63, 51.28, -14.12}, {49.57, -29.71, -28.32}, {95.19, -1.03, 2.93}, {81.29, -0.57, 0.44}, {66.89, -0.75, -0.06}, {50.76, -0.13, 0.14}, {35.63, -0.46, -0.48}, {20.64, 0.07, -0.46}}};
inline constexpr std::array<std::array<double, 3>, 24> REFERENCE_LIGHT{{{0.17370392, 0.07877345, 0.05284774}, {0.55985082, 0.2773846, 0.21086403}, {0.10421776, 0.18890956, 0.32891477}, {0.10576883, 0.15074249, 0.05083014}, {0.2274625, 0.21238975, 0.42642414}, {0.11534839, 0.50743597, 0.41110571}, {0.74598207, 0.20205432, 0.02984101}, {0.0587406, 0.10118277, 0.38773375}, {0.56017578, 0.08008864, 0.11456416}, {0.10917402, 0.04199031, 0.13812929}, {0.33283856, 0.49734639, 0.04257717}, {0.77113924, 0.35782642, 0.0204191}, {0.02094946, 0.04753711, 0.28411973}, {0.04610144, 0.29204359, 0.06147102}, {0.44620582, 0.03635332, 0.04053548}, {0.84182152, 0.57430667, 0.0046272}, {0.52237563, 0.07776051, 0.28928746}, {-0.04390818, 0.2336747, 0.37717679}, {0.87966939, 0.88493976, 0.83418299}, {0.58458606, 0.5921105, 0.58443474}, {0.35775048, 0.36704187, 0.36523928}, {0.19012381, 0.19084742, 0.18979936}, {0.08594301, 0.08872688, 0.08979744}, {0.03135913, 0.03149278, 0.03232022}}};
inline constexpr double SEEN_SHARE = 99.5;
inline constexpr int SEEN_SIDE = 4032;
inline constexpr double SEEN_TOP = 0.9;
inline constexpr int STRIP = 256;
inline constexpr double WEIGHED_LEAST = 0.02;

}  // namespace frame::raw

namespace frame::even {

inline constexpr double APART_MOST = 1.3;
inline constexpr double BORDER_FAR = 0.05;
inline constexpr double BORDER_LEFT = 0.045;
inline constexpr double BORDER_LIGHT = 0.12;
inline constexpr int BORDER_MISSING = 1;
inline constexpr double BORDER_NEAR = 0.012;
inline constexpr double BORDER_SHARE = 0.7;
inline constexpr double BORDER_STEP = 0.01;
inline constexpr int BORDER_STEPS = 5;
inline constexpr double CHART_ABOUT = 0.75;
inline constexpr double DARK = 0.02;
inline constexpr double ERROR_LEAST = 0.01;
inline constexpr double GAIN_MOST = 4.0;
inline constexpr int LAMP_FEW = 400;
inline constexpr double LAMP_HERE = 0.25;
inline constexpr double LAMP_IN = 0.03;
inline constexpr double LAMP_LEAST = 0.8;
inline constexpr double LAMP_LEFT = 0.2;
inline constexpr int LAMP_MARKS = 40;
inline constexpr double LAMP_SHAPE = 0.25;
inline constexpr int LAMP_SIDE = 1024;
inline constexpr double LAMP_WORTH = 1.3;
inline constexpr double LEFT_MOST = 0.07;
inline constexpr std::array<double, 3> LUMA{0.2126, 0.7152, 0.0722};
inline constexpr double ODD = 1.5;
inline constexpr double RING_DOUBT = 1.25;
inline constexpr double RING_FAR = 0.45;
inline constexpr double RING_NEAR = 0.035;
inline constexpr double RING_OUT = 0.03;
inline constexpr double RING_SURE = 1.1;
inline constexpr int ROUNDS = 8;
inline constexpr int SIDE = 384;
inline constexpr int SIDES_LEAST = 2;
inline constexpr int SIDE_FEW = 48;
inline constexpr double SPREAD_LEAST = 1.06;
inline constexpr double SPREAD_MOST = 4.0;
inline constexpr double TINT = 0.1;
inline constexpr double TINT_MOST = 0.15;
inline constexpr double TOP = 0.97;

}  // namespace frame::even

namespace frame::glint {

inline constexpr double BLUR = 0.7;
inline constexpr int BLUR_WIDE = 7;
inline constexpr double KEEP = 0.6;
inline constexpr int LENGTH = 17;
inline constexpr int LENGTH_LEAST = 7;
inline constexpr double LOW = 0.03;
inline constexpr int MARGIN = 32;
inline constexpr double REL = 0.35;
inline constexpr double SOFT = 2.0;
inline constexpr double SPAN = 1.06;
inline constexpr int WAYS = 8;
inline constexpr double WHITE = 0.25;

}  // namespace frame::glint
