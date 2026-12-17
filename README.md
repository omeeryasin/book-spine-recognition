# Book Spine Recognition

Which books are on this shelf? This project answers that from a single photo of a bookshelf: it finds every
book spine, reads the text on it and matches it to a catalogue of titles. It uses only classical image
processing, with no training data.

*A term project for EE 475 Introduction to Image Processing, Boğaziçi University, 2026-2027 Fall.*

<p align="center"><img src="figures/final_spines.jpg" width="80%" alt="Spine regions found on IMG_9468"></p>

## Idea

Each book is a tall, narrow region between two near-vertical borders. So the first part finds these borders
and cuts the shelf into spine regions. The second part reads the letters in each region with templates and
looks for the title that fits them best. If no title clearly fits, the region gets "no book".

The photos are hard: spines are tilted, the light is uneven, fonts are very different, and some regions are
not books at all (gaps, dark sides of books, shelf edges).

## How it works

### Part 1: Spine segmentation (`term_project.m`)

**1. Pre-processing and edges.** The photo is downscaled, median filtered and its contrast is equalized.
The gradient is computed on the colour image, so borders between books of the same brightness but a different
colour are also found.

![Gradient](figures/gradient.jpg)

**2. Borders.** Long horizontal edges (shelf boards) split the photo into shelf rows. In each row, a Hough
transform finds near-vertical lines. A line is kept only if it is supported along the whole spine height,
lines that are too close or that cross are removed, and a second pass looks for missed borders in very wide
gaps.

![Borders](figures/borders.jpg)

**3. Split check.** Each region is straightened from the full-resolution photo and searched once more for a
missed border between two similar books.

### Part 2: Text recognition (`spine_ocr.m`)

**4. Letter candidates.** Each region is straightened with a homography and turned so its text is horizontal.
An adaptive threshold makes two masks, one for dark text and one for bright text. Connected white pixels form
one blob, and blobs of letter size become letter candidates.

**5. Character recognition.** Each candidate box $P$ and each template $Q$ are resized to $32 \times 32$ and
compared by normalized cross-correlation:

$$
\mathrm{NCC}(P, Q) = \frac{\sum_{i,j} (P_{ij} - \bar P)(Q_{ij} - \bar Q)}{\sqrt{\sum_{i,j} (P_{ij} - \bar P)^2}\,\sqrt{\sum_{i,j} (Q_{ij} - \bar Q)^2}}
$$

It is $1$ for the same shape and does not change with brightness or contrast. There are 1116 templates:
62 characters (A-Z, a-z, 0-9) in 3 fonts, 2 weights and 3 widths. The template with the highest NCC gives the
letter, and a box whose best NCC is below 0.55 is dropped.

![Character recognition](figures/recognition.jpg)

**6. Catalogue matching.** Two ways are compared. *Letter by letter* compares the read text $o$ with the
title $t_k$ and author $a_k$ of every book, using the edit distance $\Delta$:

$$
d_k = \frac{\Delta(t_k, o) + \Delta(a_k, o)}{|t_k| + |a_k|}
$$

*Catalogue guided* uses the same formula, but instead of one letter per box it keeps all NCC scores. The
letters of each title are aligned with the boxes at a cost of $1 - \mathrm{NCC}$ per letter, so a letter that
is almost right costs very little. Each cost is then compared with the title's median over all regions:

$$
r_{nk} = d_{nk} - \operatorname{median}_{n'} d_{n'k}
$$

A title is given only if it beats the second best title by at least 0.02. Otherwise the region gets
"no book".

![Catalogue matching](figures/catalogue_matching.jpg)

## Results

Three shelf photos, with 29 books and 13 regions that are not books:

| Photo | Books | Letter by letter | Catalogue guided | True title ranked first | Wrong titles | Non-books rejected |
|---|---|---|---|---|---|---|
| IMG_9468 | 14 | 10 | 13 | 13 | 0 | 8/8 |
| IMG_9486 | 7 | 1 | 4 | 6 | 0 | 2/2 |
| IMG_9489 | 8 | 2 | 3 | 5 | 0 | 3/3 |
| **Total** | **29** | **13 (45%)** | **20 (69%)** | **24 (83%)** | **0** | **13/13** |

- Catalogue-guided matching names **20 of 29** books correctly, against 13 for letter by letter.
- For **24 of 29** books the true title is ranked first in the whole catalogue. In 4 of them the second title
  is too close (lead below 0.02), so the method says "no book" instead of taking a risk.
- **No wrong title** is ever given, and all 13 non-book regions get "no book".

Most missed books have very narrow fonts, where most letters are read as l, t or f.

## Repository structure

```
.
├── term_project.m              # part 1: spine segmentation
├── spine_ocr.m                 # part 2: text recognition and catalogue matching
├── make_report_figures.m       # figures for the report
├── IMG_9468.jpg, IMG_9486.jpg, IMG_9489.jpg    # test photos
├── IMG_*_titles.csv            # true title and author of each spine region
├── ocr_results_IMG_*.csv       # results for each photo
├── figures/                    # figures used in this README
├── report/
│   └── EE475_report.pdf
├── presentation/
│   └── EE475_presentation.pptx
└── LICENSE
```

## How to run

The code and the photos must be in the same folder. In MATLAB (with the Image Processing Toolbox):

```matlab
setenv('SPINE_IMAGE', 'IMG_9468.jpg');
spine_ocr        % runs term_project.m first, then reading and matching
```

`spine_ocr` reads the true titles from `<photo name>_titles.csv` and writes `ocr_results_<photo name>.csv`.
`make_report_figures` runs everything on the three photos and saves the step-by-step figures to
`report_figures/`.

## References

1. R. C. Gonzalez and R. E. Woods, *Digital Image Processing*, 4th ed., Pearson, 2018.
2. R. O. Duda and P. E. Hart, "Use of the Hough transformation to detect lines and curves in pictures,"
   *Communications of the ACM*, vol. 15, no. 1, pp. 11-15, 1972.
3. D. Bradley and G. Roth, "Adaptive thresholding using the integral image," *Journal of Graphics Tools*,
   vol. 12, no. 2, pp. 13-21, 2007.
4. J. P. Lewis, "Fast template matching," in *Vision Interface*, 1995, pp. 120-123.
5. V. I. Levenshtein, "Binary codes capable of correcting deletions, insertions, and reversals,"
   *Soviet Physics Doklady*, vol. 10, no. 8, pp. 707-710, 1966.
6. A. Llabrés, A. U. Dey, D. Karatzas, and E. Valveny, "Image-text matching for large-scale book collections,"
   in *DAS 2024*, LNCS 14994, Springer, 2024, pp. 89-102.

## Authors

Hüseyin Miraç Sözen (spine segmentation) and Ömer Yasin Çur (text recognition and catalogue matching),
Boğaziçi University, Electrical and Electronics Engineering.

Released under the MIT License (see LICENSE).
