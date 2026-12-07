/* The scan of three, for whoever is no C++: the phone's Swift, a test.
 * `server/src/frame_server/imaging/reflections.py` is what it does and why. */
#ifndef FRAME_SCAN_H
#define FRAME_SCAN_H

#ifdef __cplusplus
extern "C" {
#endif

/* What a merge came to (`Merged` there), and what its time went on. */
typedef struct frame_scan_note {
    int used;       /* side photographs that could be laid over the first */
    double removed; /* the share of the first's light within the work taken off */
    int doubt;      /* the photographs do not show one flat work in one light */
    /* Seconds: the files read, each part of the merge, the file written. */
    double read, laid, own, layer, mended, whole, written;
    int coloured;   /* the side photographs' colours were brought to the first's by `same` */
} frame_scan_note;

/* `first` without the reflections the `count` photographs of `sides` do
 * not share, within `corners` (the work: x and y of its top left, top
 * right, bottom right and bottom left, 0–1 across and down), written to
 * `into`. All of them .npy files, rows × columns × 3 of 8 bits, RGB.
 * `anyway`: also of photographs that show no one flat work. `same`: a
 * picture by the side photographs' camera from where the first was taken
 * (such a file, or null): their colours are brought to the first's by it
 * (`_coloured` there). Zero when it went well; else what went wrong is
 * said in `error`. */
int frame_scan_merge_files(const char* first, const char* const* sides, int count, const char* same,
                           const double* corners, int anyway, const char* into, frame_scan_note* note, char* error,
                           int error_size);

/* The photograph at `path` (.npy, rows × columns × 3 of 8 bits, RGB) in
 * the colours a colour chart gives it, in place: `tables` the file the
 * server gives of the chart it read (`colorchecker.tables`). Done to each
 * of a scan's photographs before `frame_scan_merge_files`. Zero when it
 * went well; else what went wrong is said in `error`, and the file is as
 * it was. */
int frame_scan_chart_file(const char* path, const char* tables, char* error, int error_size);

/* How a lens bends what it draws is said by the one measured term `k1`
 * about the photograph's middle, or (`count` above 0) by the camera's own
 * `table` of `count` values about the lens's middle (`centre_x`,
 * `centre_y`: 0–1 across and down the photograph): `imaging/lens.py`
 * `Bend` on the server, which tells the phone which.
 *
 * The picture at `path` (.npy, rows × columns × 3 of 8 bits) as a lens
 * without that bend would have drawn it, in place: the server's
 * `lens.straight`. Zero when it went well; else what went wrong is said in
 * `error`, and the file is as it was. */
int frame_scan_straight_file(const char* path, double k1, const double* table, int count, double centre_x,
                             double centre_y, char* error, int error_size);

/* The same of `pixels` (rows × columns × 3 bytes, a row after another), in
 * place: what the phone shows of a photograph. */
int frame_scan_straight_pixels(unsigned char* pixels, int rows, int columns, double k1, const double* table,
                               int count, double centre_x, double centre_y, char* error, int error_size);

/* `points` (x and y of each of `many`, 0–1 across and down a photograph of
 * `columns` by `rows`) set on the photograph as taken, put where they are
 * on it straightened (`lens.moved`); `back` not zero: set on it
 * straightened, put where they are on it as taken (`lens.bent`). In place. */
int frame_scan_lens_points(double* points, int many, int columns, int rows, double k1, const double* table,
                           int count, double centre_x, double centre_y, int back, char* error, int error_size);

/* A colour chart read in the sensor's light on the phone (Mateusz
 * 2026-12-05: "Musimy przepisać szukanie karty i korektę koloru na
 * telefon"): `imaging/rawchart.py` and `imaging/brightness.py`.
 *
 * What was found: whether, its corners (x and y of four, 0–1 across and
 * down), the matrix from the sensor's light to true light (3 rows of 4:
 * three colours and the lens's veil, row after row), how far its patches
 * are off once put back, and how many counted. */
typedef struct frame_scan_raw_chart {
    int found;
    double corners[8];
    double matrix[12];
    double left;
    int used;
} frame_scan_raw_chart;

/* The chart in `light` (rows × columns × `channels` floats, 3 or 4, the
 * sensor's light, a row after another; no longer than 4032 is all that is
 * looked at): `rawchart.find`. Zero when it went well (found or not). */
int frame_scan_raw_find(const float* light, int rows, int columns, int channels, frame_scan_raw_chart* chart,
                        char* error, int error_size);

/* The same with its patches no farther off than `most` once put back
 * (`rawchart.find`'s `most`): a chart in the camera's running picture,
 * which is not the sensor's light, known for one so that the work's
 * outline is not drawn about it. Its matrix is not to put colours back by. */
int frame_scan_raw_seen(const float* light, int rows, int columns, int channels, double most,
                        frame_scan_raw_chart* chart, char* error, int error_size);

/* `light` (as above) as true light by `matrix` (12, row after row), into
 * `into` (rows × columns × 3 bytes, sRGB). Done strip by strip of a 48 MP
 * photograph. */
int frame_scan_raw_true(const float* light, int rows, int columns, int channels, const double* matrix,
                        unsigned char* into, char* error, int error_size);

/* `pixels` (rows × columns × 3 bytes, true colours) as light as `bright`
 * (0 the chart's … 1 the phone's) has it, in place: `brightness.apply`. */
int frame_scan_bright_pixels(unsigned char* pixels, int rows, int columns, double bright, char* error,
                             int error_size);

/* The room's light taken out of a photograph of a work, told by the wall
 * around it (Mateusz 2026-12-05 17:21 UTC): `imaging/evenness.py`.
 *
 * How the light goes across the photograph (`Field` there): whether a
 * wall told it, the log of light as a polynomial of the place (x and y
 * from -0.5 to 0.5: 1, x, y, x², x·y, y²), the logs of red and of blue
 * over green as planes, the place where nothing changes (0–1 across and
 * down), how far the wall is off the field, how many of the work's sides
 * had a wall, and how many times the light differs across the work. */
typedef struct frame_scan_even_field {
    int found;
    double light[6];
    double red[3];
    double blue[3];
    double at[2];
    double left;
    int sides;
    double spread;
    int border; /* told by the work's own plain border (a passe-partout), not by the wall */
    int lamp;   /* told by the phone's lamp (frame_scan_even_lamp), not by wall or border */
} frame_scan_even_field;

/* The field in `pixels` (rows × columns × 3 bytes, sRGB, the whole
 * photograph, at any size) by the wall about `work` (x and y of its four
 * corners, 0–1 across and down; `surround` its frame's and `chart` a
 * colour chart's, or null): `evenness.find`. Zero when it went well
 * (found or not). */
int frame_scan_even_find(const unsigned char* pixels, int rows, int columns, const double* work,
                         const double* surround, const double* chart, frame_scan_even_field* field, char* error,
                         int error_size);

/* The field in `pixels` (as above; `rows` × `columns`) by the scan's
 * pair where no wall and no border tells it: the work from one place
 * without the phone's lamp (`room`) and with it (`lit`), each
 * `pair_rows` × `pair_columns` floats, the sensor's green 0–1 of its own
 * photograph; `scale` what `lit` is multiplied by to be at `room`'s
 * exposure; `focal` the pair's lens over its picture's diagonal; `work`
 * and `chart` as above: `evenness.by_lamp`. Zero when it went well
 * (found or not). */
int frame_scan_even_lamp(const float* room, const float* lit, int pair_rows, int pair_columns, double scale,
                         const unsigned char* pixels, int rows, int columns, const double* work,
                         const double* chart, double focal, frame_scan_even_field* field, char* error,
                         int error_size);

/* `pixels` (as above, the photograph the field was found in, at any
 * size) in even light, in place: `evenness.apply`. */
int frame_scan_even_pixels(unsigned char* pixels, int rows, int columns, const frame_scan_even_field* field,
                           char* error, int error_size);

/* The sparks a canvas's weave and a paint's ridges throw back at the
 * camera (Mateusz 2026-12-07), taken out of `pixels` (rows × columns × 3
 * bytes, sRGB, the whole photograph) in place, within `work` (x and y of
 * the work's four corners, 0–1 across and down; null: all of it), with
 * lines `length` pixels long (frame_scan_glints_length): `glints.apply`.
 * His to turn on, never done by itself: it greys small white print. */
int frame_scan_glints_pixels(unsigned char* pixels, int rows, int columns, const double* work, int length,
                             char* error, int error_size);

/* How long that line is for a work whose longer side is `pixels` in the
 * photograph and `millimetres` on the wall (0 where nobody measured):
 * `glints.length`. */
int frame_scan_glints_length(double pixels, double millimetres);

/* The cells a way from the phone's picture to the chart's colours has
 * (`rawchart.CELLS` cubed, three floats each). */
int frame_scan_raw_cells(void);

/* That way (`rawchart.learn`) from `picture` and `truth` (the same
 * photograph both ways, rows × columns × 3 bytes each) into `table`
 * (`frame_scan_raw_cells()` × 3 floats). */
int frame_scan_raw_learn(const unsigned char* picture, const unsigned char* truth, int rows, int columns,
                         float* table, char* error, int error_size);

/* The photograph at `path` (.npy, rows × columns × 3 of 8 bits) put
 * through `table` (`rawchart.through`), in place: each side photograph of
 * a scan whose first one the phone put in its chart's colours. */
int frame_scan_raw_through_file(const char* path, const float* table, char* error, int error_size);

/* A scene made up (a work under glass, a lamp in it, photographed three
 * times), `side` pixels long, merged: nothing is read or written. For a
 * test, and to time a phone without a scan at hand. */
int frame_scan_made_up(int side, frame_scan_note* note, char* error, int error_size);

/* A museum photograph cut down to the work by the phone's model (`Kadr`),
 * with no Claude: `server/src/frame_server/imaging/crop_model.py`.
 *
 * `pixels` (rows × columns × 3 bytes, RGB, a row after another) as the
 * model takes it, into `into`: 3 × `side` × `side` floats 0–255, a colour
 * after another, the photograph shrunk into the middle of black; `box`:
 * its left, top, width and height there. Zero when it went well. */
int frame_crop_letterbox(const unsigned char* pixels, int rows, int columns, int side, float* into, int* box,
                         char* error, int error_size);

/* What the model's answer about `pixels` comes to: `logits` its `masks`
 * (2 × `side` × `side`: the work, the frame or passe-partout around it,
 * before the sigmoid), `sure` its `cut`, a cut at `cut_at` (`SURE`, a
 * painting's own model `PAINTING_SURE`: `crop_model.sure_of`). The work's corners set on the
 * photograph's edges into `work`, the outer edge around it into
 * `surround` (x and y of the top left, top right, bottom right and bottom
 * left, 0–1 across and down); `found`: 1 when there is a work, 2 when
 * there is a surround (both: 3). 1 cut it, 0 it wants no cut, 2 unsure
 * (left whole, for the owner); -1 when it went wrong (said in `error`). */
int frame_crop_find(const unsigned char* pixels, int rows, int columns, const float* logits, int side, double sure,
                    double cut_at, double* work, double* surround, int* found, char* error, int error_size);

/* A print's `sheet` (corners as `frame_crop_find` gives them, on `pixels`)
 * cut down round its impression when its paper's widest margin is more
 * than `over` of the impression's shorter side (`PLATE_OVER`): into `cut`
 * the impression and `PLATE_MARGIN` of it round it, the same on every
 * side, never past the sheet; into `plate` the impression alone. `found`:
 * 3 when both are there. 1 when the sheet is cut
 * down, 0 when it stays; -1 when it went wrong (said in `error`).
 * `server/src/frame_server/imaging/crop_model.py`'s `plate`. */
int frame_crop_plate(const unsigned char* pixels, int rows, int columns, const double* sheet, double over,
                     double* cut, double* plate, int* found, char* error, int error_size);

/* How far (degrees) `quad` (corners as `frame_crop_find` gives them) is
 * from an upright rectangle on a photograph `columns` × `rows`.
 * `crop_model.upright_off`. */
double frame_crop_upright(const double* quad, int rows, int columns);

/* Our restorer on the phone (Mateusz 2026-11-27: „Wszystko.”), around its model:
 * `server/src/frame_server/imaging/descreen.py` and `restorer.py`.
 *
 * `pixels` (rows × columns × 3 bytes, RGB) with a printed screen taken out
 * (`descreened`), in place: what the model is given. `found`: the screen's
 * points (0: none; a small picture loses its finest grain all the same).
 * Zero when it went well; -1 when it went wrong (said in `error`). */
int frame_restore_descreen(unsigned char* pixels, int rows, int columns, int* found, char* error, int error_size);

/* The model's `drawn` (`drawn_rows` × `drawn_columns` × 3 bytes, four times
 * `picture`, which `frame_restore_descreen` made) brought to 2K
 * (`LONGEST`) and to `picture`'s proportions (`restorer.fit`) and put in
 * its colours, keeping `share` of what was drawn finer (`DRAWN`:
 * `restorer.recoloured`), into `into` (room for 2048 × 2048 × 3 bytes): its
 * size into `into_rows`, `into_columns`. `laid`: 0 when the drawing did not
 * lie on its picture and was kept as drawn. Zero when it went well; -1
 * when it went wrong (said in `error`). */
int frame_restore_colours(const unsigned char* picture, int rows, int columns, const unsigned char* drawn,
                          int drawn_rows, int drawn_columns, double share, unsigned char* into, int* into_rows,
                          int* into_columns, int* laid, char* error, int error_size);

/* No more threads than these from now on (0: as many as there are cores). */
void frame_scan_threads(int threads);

/* What the core was built of, in a line. */
const char* frame_scan_built(void);

#ifdef __cplusplus
}
#endif

#endif
