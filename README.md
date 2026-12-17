# Book Spine Recognition

EE 475 Introduction to Image Processing, term project (Fall 2026, Boğaziçi University).
Hüseyin Miraç Sözen and Ömer Yasin Çur.

From one photo of a bookshelf, the program finds each book spine, reads the text on it and
matches it to a catalogue of titles. It uses only classic image processing (MATLAB), with no
training data.

## Pipeline

1. **Spine segmentation** (`term_project.m`): pre-processing, shelf rows, vertical edge map,
   Hough transform for near-vertical lines, border selection, and a split check at full
   resolution.
2. **Text recognition** (`spine_ocr.m`): each spine is straightened (homography), binarized with
   an adaptive threshold for dark and for bright text, and cut into letter candidates
   (connected components).
3. **Character recognition**: each candidate is compared with 1116 letter and digit templates
   (3 fonts, 2 weights, 3 widths) by normalized cross-correlation (NCC).
4. **Catalogue matching**: letter by letter (edit distance) and catalogue guided (the title is
   aligned with all NCC scores, cost 1 - NCC per letter). A title is given only if it clearly
   beats the second best; otherwise the region gets "no book".

## Results

Three shelf photos, 29 books and 13 regions that are not books:

| Method | Books found |
|---|---|
| Letter by letter | 13 / 29 |
| Catalogue guided | 20 / 29 |

With catalogue-guided matching the true title ranks first for 24 of 29 books, no wrong title
is given, and all 13 non-book regions get "no book".

## How to run

Put the files in one folder and run in MATLAB (Image Processing Toolbox needed):

```matlab
setenv('SPINE_IMAGE', 'IMG_9468.jpg');
spine_ocr            % runs term_project.m first, then the OCR and matching
```

`spine_ocr` reads the true titles from `<photo name>_titles.csv` and writes
`ocr_results_<photo name>.csv`. `make_report_figures` runs the pipeline on all three photos
and saves the step-by-step figures to `report_figures/`.

## Files

| File | Content |
|---|---|
| `term_project.m` | spine segmentation |
| `spine_ocr.m` | text recognition and catalogue matching |
| `make_report_figures.m` | figures for the report |
| `IMG_9468.jpg`, `IMG_9486.jpg`, `IMG_9489.jpg` | test photos |
| `IMG_*_titles.csv` | true title and author of each spine region |
| `ocr_results_IMG_*.csv` | results for each photo |
| `docs/report.pdf` | final report |
| `docs/presentation.pptx` | final presentation |
