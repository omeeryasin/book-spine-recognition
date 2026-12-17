function make_report_figures(photos)
% Runs the whole pipeline (spine_ocr.m, which first runs term_project.m)
% on each photo and saves one figure per step to ./report_figures.
% The pipeline files are not changed. The figures are drawn from the
% variables the two scripts leave in the workspace. Some OCR internals
% (binary masks, letter boxes) are local to spine_ocr.m, so the same
% steps are repeated here with the same settings, only for drawing.
%
% Usage:  make_report_figures
%         make_report_figures({'IMG_9468.jpg'})

if nargin < 1
    photos = {'IMG_9468.jpg', 'IMG_9486.jpg', 'IMG_9489.jpg'};
end
projDir = fileparts(mfilename('fullpath'));
outDir  = fullfile(projDir, 'report_figures');
if ~exist(outDir, 'dir'), mkdir(outDir); end

for p = 1:numel(photos)
    [~, base] = fileparts(photos{p});
    fprintf('\n===== %s =====\n', photos{p});
    t0 = tic;
    S = runPipeline(photos{p});
    runTime = toc(t0);
    close all;
    prefix = fullfile(outDir, base);
    writeSummary(S, prefix, runTime);
    drawSegmentationSteps(S, prefix);
    drawOcrSteps(S, prefix);
    if p == 1
        drawTemplates(S, fullfile(outDir, 'templates'));
    end
    fprintf('%s done (pipeline %.1f s)\n', base, runTime);
end
fprintf('All figures saved to %s\n', outDir);
end

%% ------------------------------------------------------------------------
function zzS = runPipeline(zzPhoto)
% Both scripts run in THIS workspace (term_project.m starts with "clear"),
% so all their variables are collected into one struct at the end.
setenv('SPINE_IMAGE', zzPhoto);
spine_ocr;
zzNames = who;
zzS = struct();
for zzK = 1:numel(zzNames)
    zzS.(zzNames{zzK}) = eval(zzNames{zzK});
end
end

%% ------------------------------------------------------------------------
function writeSummary(S, prefix, runTime)
fid = fopen([prefix '_summary.txt'], 'w', 'n', 'UTF-8');
fprintf(fid, 'photo: %s\n', S.imageName);
fprintf(fid, 'full size: %d x %d, working size: %d x %d, scale: %.4f\n', ...
    S.fullW, S.fullH, S.W, S.H, S.scale);
fprintf(fid, 'shelf rows: %d\n', S.nRows);
for k = 1:S.nRows
    fprintf(fid, '  row %d: image rows %d to %d (working resolution)\n', ...
        k, S.rows(k, 1), S.rows(k, 2));
end
fprintf(fid, 'Hough candidates after support check: %d\n', numel(S.allCands));
fprintf(fid, 'selected borders: %d\n', sum(cellfun(@numel, S.borders)));
fprintf(fid, 'regions before split check: %d\n', S.nBefore);
fprintf(fid, 'splits: %d\n', size(S.splitLines, 1));
fprintf(fid, 'final spine regions: %d\n', numel(S.spines));
fprintf(fid, 'templates: %d\n', size(S.T, 1));
fprintf(fid, 'run time (segmentation + OCR): %.1f s\n', runTime);
if isfield(S, 'correct')
    fprintf(fid, ['hard: %d of %d books, %d wrong titles, ' ...
        '%d of %d non-book regions rejected\n'], ...
        sum(S.correct & S.isBook), sum(S.isBook), ...
        sum(S.isBook & ~S.correct & S.predicted ~= ""), ...
        sum(S.correct & S.isNon), sum(S.isNon));
    fprintf(fid, ['soft: %d of %d books, %d wrong titles, ' ...
        '%d of %d non-book regions rejected\n'], ...
        sum(S.softCorrect & S.isBook), sum(S.isBook), ...
        sum(S.isBook & ~S.softCorrect & S.softPred ~= ""), ...
        sum(S.softCorrect & S.isNon), sum(S.isNon));
end
fprintf(fid, '\nspine\tscore\tchars\tocrText\n');
for n = 1:numel(S.spines)
    fprintf(fid, '%d\t%.2f\t%d\t%s\n', n, S.ocrScore(n), S.ocrChars(n), S.ocrText(n));
end
fclose(fid);

writetable(S.results, [prefix '_results.csv'], 'Encoding', 'UTF-8');

% Spine polygons (full resolution): n, x1 y1 x2 y2 x3 y3 x4 y4 (TL TR BR BL)
P = zeros(numel(S.spines), 9);
for n = 1:numel(S.spines)
    P(n, :) = [n, reshape(S.spines(n).polygon.', 1, [])];
end
writematrix(P, [prefix '_polygons.csv']);
end

%% ------------------------------------------------------------------------
function drawSegmentationSteps(S, prefix)
y1 = max(1, min(S.rows(:, 1)) - 25);       % vertical range of the books
y2 = min(S.H, max(S.rows(:, 2)) + 25);

% 01 Pre-processing (saved as plain images, 1 pixel = 1 pixel)
imwrite(imresize(S.I, S.scale), [prefix '_01a_downscaled.png']);
imwrite(S.Is, [prefix '_01b_median.png']);
imwrite(S.Ie, [prefix '_01c_clahe.png']);

% 02 Colour gradient magnitude
imwrite(mat2gray(S.mag, [0, prctile(S.mag(:), 99)]), [prefix '_02_gradient.png']);

% 03 Shelf rows
isBoard = S.boardProfile > S.shelfProfThr;
rows0 = findRuns(~isBoard(:), round(S.minRowFrac * S.H));
if isempty(rows0), rows0 = [1 S.H]; end
imwrite(S.horiz, [prefix '_03a_horizontal_edges.png']);
f = newFig(1500, 560);
tl = tiledlayout(f, 1, 3, 'TileSpacing', 'compact', 'Padding', 'compact');
ax = nexttile(tl);
imshow(S.horiz, 'Parent', ax);
title(ax, 'Uzun yatay kenarlar (raf tahtası)');
ax = nexttile(tl);
plot(ax, S.boardProfile, 1:S.H, 'b-', 'LineWidth', 1); hold(ax, 'on');
xline(ax, S.shelfProfThr, 'r--', 'LineWidth', 1);
set(ax, 'YDir', 'reverse'); ylim(ax, [1 S.H]); xlim(ax, [0 max(0.5, max(S.boardProfile))]);
xlabel(ax, 'genişlik oranı'); ylabel(ax, 'görüntü satırı');
title(ax, 'Tahta profili ve eşik'); grid(ax, 'on');
ax = nexttile(tl);
imshow(S.Ie, 'Parent', ax); hold(ax, 'on');
for k = 1:size(rows0, 1)
    rectangle(ax, 'Position', [1, rows0(k,1), S.W - 1, rows0(k,2) - rows0(k,1)], ...
        'EdgeColor', 'y', 'LineWidth', 1.5, 'LineStyle', '--');
end
for k = 1:S.nRows
    rectangle(ax, 'Position', [1, S.rows(k,1), S.W - 1, S.rows(k,2) - S.rows(k,1)], ...
        'EdgeColor', 'c', 'LineWidth', 2);
end
title(ax, sprintf('Raf satırı (sarı) ve kitap bandı (camgöbeği): %d satır', S.nRows));
saveFig(f, prefix, '03b_shelf_rows');

% 04 Vertical edge maps (book band only)
imwrite(S.edgeRaw(y1:y2, :), [prefix '_04a_vertical_edges_raw.png']);
imwrite(S.edgeMap(y1:y2, :), [prefix '_04b_vertical_edges_long.png']);

% 05 Hough accumulator of the (last) shelf row, rho drawn horizontally
f = newFig(1500, 480);
ax = axes(f);
nz = find(any(S.HT > 0, 2));
rr = nz(1):nz(end);                         % rho range with any votes
imagesc(ax, S.rho(rr), S.theta, sqrt(S.HT(rr, :).')); hold(ax, 'on');
set(ax, 'YDir', 'normal');
colormap(ax, hot); cb = colorbar(ax); cb.Label.String = 'karekök(oy)';
plot(ax, S.rho(S.P(:, 1)), S.theta(S.P(:, 2)), 'cs', 'MarkerSize', 6, 'LineWidth', 1);
xlabel(ax, '\rho (piksel, çizginin x konumuna yakın)');
ylabel(ax, '\theta (derece, 0 = dikey)');
title(ax, sprintf('Hough akümülatörü, \\theta: -%d ile %d derece, %d tepe (camgöbeği)', ...
    S.maxTilt, S.maxTilt, size(S.P, 1)));
saveFig(f, prefix, '05_hough');

% 06 Hough candidates (strong = yellow, weak = orange)
f = newFig(1500, 700);
ax = axes(f);
imshow(S.Ie, 'Parent', ax); hold(ax, 'on');
for j = 1:numel(S.allCands)
    c = S.allCands(j);
    rowH = c.y(2) - c.y(1) + 1;
    if c.run >= S.strongFrac * rowH, col = [1 1 0]; else, col = [1 0.5 0]; end
    plot(ax, c.x, c.y, '-', 'Color', col, 'LineWidth', 1.2);
end
ylim(ax, [y1 y2]);
title(ax, sprintf('Destek kontrolünden sonra Hough adayları: %d (sarı = güçlü, turuncu = zayıf)', ...
    numel(S.allCands)));
saveFig(f, prefix, '06_candidates');

% 07 Selected borders and regions before the split check
L0 = zeros(S.H, S.W); n0 = 0;
for k = 1:S.nRows
    b = S.borders{k};
    for j = 1:numel(b) - 1
        xs = [b(j).x(1), b(j+1).x(1), b(j+1).x(2), b(j).x(2)];
        ys = [b(j).y(1), b(j+1).y(1), b(j+1).y(2), b(j).y(2)];
        if min(xs(2) - xs(1), xs(3) - xs(4)) < S.minSpineW / 2, continue; end
        n0 = n0 + 1;
        L0(poly2mask(xs, ys, S.H, S.W)) = n0;
    end
end
f = newFig(1500, 700);
ax = axes(f);
imshow(labeloverlay(S.Ie, L0, 'Transparency', 0.6, 'Colormap', lines(max(n0, 1))), ...
    'Parent', ax); hold(ax, 'on');
for k = 1:S.nRows
    for j = 1:numel(S.borders{k})
        plot(ax, S.borders{k}(j).x, S.borders{k}(j).y, 'r-', 'LineWidth', 1.5);
    end
end
ylim(ax, [y1 y2]);
title(ax, sprintf('Seçilen sınırlar: %d (kırmızı), aralarındaki bölgeler: %d', ...
    sum(cellfun(@numel, S.borders)), n0));
saveFig(f, prefix, '07_borders');

% 08 Final spines after the split check, with their numbers
f = newFig(1500, 700);
ax = axes(f);
imshow(labeloverlay(S.Ie, S.spineLabelsWork, 'Transparency', 0.6, ...
    'Colormap', lines(max(numel(S.spines), 1))), 'Parent', ax); hold(ax, 'on');
for k = 1:S.nRows
    for j = 1:numel(S.borders{k})
        plot(ax, S.borders{k}(j).x, S.borders{k}(j).y, 'r-', 'LineWidth', 1.2);
    end
end
for j = 1:size(S.splitLines, 1)
    plot(ax, S.splitLines(j, [1 3]) * S.scale, S.splitLines(j, [2 4]) * S.scale, ...
        'c-', 'LineWidth', 2);
end
for n = 1:numel(S.spines)
    q = S.spines(n).polygon * S.scale;
    text(ax, mean(q(:, 1)), mean(q(:, 2)), num2str(n), 'FontSize', 9, ...
        'FontWeight', 'bold', 'HorizontalAlignment', 'center', ...
        'BackgroundColor', 'w', 'Margin', 1);
end
ylim(ax, [y1 y2]);
title(ax, sprintf('Son sırt bölgeleri: %d (kırmızı = sınır, camgöbeği = %d bölme)', ...
    numel(S.spines), size(S.splitLines, 1)));
saveFig(f, prefix, '08_final_spines');
end

%% ------------------------------------------------------------------------
function drawOcrSteps(S, prefix)
nS = numel(S.spines);
u = S.opt.upscale;

% Read every spine again with the same steps, keeping the details.
D = cell(nS, 1); C = cell(nS, 1); best = zeros(nS, 1);
for n = 1:nS
    C{n} = straightenSpine(S.I, S.spines(n).polygon);
    G = rgb2gray(C{n});
    d1 = readTextDetail(rot90(G, S.rots(1)), S.T, S.tLabel, S.tClass, S.opt);
    d2 = readTextDetail(rot90(G, S.rots(2)), S.T, S.tLabel, S.tClass, S.opt);
    if d2.total > d1.total, D{n} = d2; best(n) = 2; else, D{n} = d1; best(n) = 1; end
    D{n}.G = rot90(G, S.rots(best(n)));
    if D{n}.txt ~= S.ocrText(n)
        fprintf('WARNING: spine %d text differs from spine_ocr.m\n', n);
    end
end

% 09 Straightened spines (upright, same height), numbered
Hc = 600; gap = 10; top = 40;
tiles = cell(1, nS); xc = zeros(1, nS); x = 0;
for n = 1:nS
    t = imresize(C{n}, [Hc NaN]);
    tiles{n} = t;
    xc(n) = x + size(t, 2) / 2;
    x = x + size(t, 2) + gap;
end
M = uint8(255 * ones(Hc + top, x - gap, 3));
x = 0;
for n = 1:nS
    w = size(tiles{n}, 2);
    M(top + (1:Hc), x + (1:w), :) = tiles{n};
    x = x + w + gap;
end
f = newFig(1600, 620);
ax = axes(f, 'Position', [0.01 0.01 0.98 0.92]);
imshow(M, 'Parent', ax); hold(ax, 'on');
for n = 1:nS
    text(ax, xc(n), top / 2, num2str(n), 'FontSize', 9, 'FontWeight', 'bold', ...
        'HorizontalAlignment', 'center');
end
title(ax, 'Her bölge tam çözünürlüklü fotoğraftan kesilip düzleştirildi');
saveFig(f, prefix, '09_straightened');

% 10 One example spine: binarization and letters
[~, ex] = max(S.ocrChars);
d = D{ex};
f = newFig(1500, 900);
tl = tiledlayout(f, 4, 1, 'TileSpacing', 'compact', 'Padding', 'compact');
ax = nexttile(tl); imshow(d.R, 'Parent', ax);
title(ax, sprintf('Sırt %d: gri ton, yazı yatay olacak şekilde çevrildi, x%d büyütüldü', ex, u));
ax = nexttile(tl); imshow(d.masks{1}, 'Parent', ax);
title(ax, 'Koyu yazı: uyarlamalı eşik, ters çevrildi, kenara değen nesneler silindi');
ax = nexttile(tl); imshow(d.masks{2}, 'Parent', ax);
title(ax, 'Açık yazı: uyarlamalı eşik, kenara değen nesneler silindi');
ax = nexttile(tl); imshow(d.R, 'Parent', ax); hold(ax, 'on');
drawLetters(ax, d, 1);
title(ax, sprintf('Kullanılan harfler (yeşil, bir satırda) ve atılanlar (sarı): "%s"', d.txt), ...
    'Interpreter', 'none');
saveFig(f, prefix, '10_binarization_example');

% 10c Glyph score table of the same spine (used by the soft matching)
if ~isempty(d.Sg)
    f = newFig(1400, 520);
    ax = axes(f);
    imagesc(ax, d.Sg.'); colormap(ax, parula); cb = colorbar(ax); cb.Label.String = 'NCC';
    set(ax, 'YTick', 1:numel(S.classes), 'YTickLabel', cellstr(S.classes(:)), 'FontSize', 7);
    xlabel(ax, 'glif (okuma sırası)'); ylabel(ax, 'harf sınıfı');
    title(ax, sprintf('Sırt %d: her glifin her harf sınıfıyla en iyi NCC değeri', ex));
    saveFig(f, prefix, '10c_glyph_scores');
end

% 11 Every spine: letters found and text read
per = 6;
for g = 1:ceil(nS / per)
    ids = (g - 1) * per + 1 : min(g * per, nS);
    f = newFig(1500, 170 * numel(ids) + 40);
    tl = tiledlayout(f, numel(ids), 1, 'TileSpacing', 'compact', 'Padding', 'compact');
    for n = ids
        ax = nexttile(tl);
        imshow(D{n}.G, 'Parent', ax); hold(ax, 'on');
        drawLetters(ax, D{n}, u);
        dirs = {'sağa çevrildi', 'sola çevrildi'};
        title(ax, sprintf('Sırt %d (%s, skor %.1f): %s', n, dirs{best(n)}, ...
            S.ocrScore(n), S.ocrText(n)), 'Interpreter', 'none', 'FontSize', 9);
    end
    saveFig(f, prefix, sprintf('11_reading_%d', g));
end

% 12 Catalogue matching (only when the true titles are known)
if isfield(S, 'softAll')
    rel = S.softAll - median(S.softAll, 1);
    f = newFig(1500, 26 * nS + 330);
    ax = axes(f);
    imagesc(ax, rel); colormap(ax, parula); hold(ax, 'on');
    cb = colorbar(ax); cb.Label.String = 'maliyet - başlığın medyan maliyeti';
    for n = 1:nS
        [~, j] = min(rel(n, :));
        if S.softPred(n) ~= ""
            plot(ax, j, n, 'wo', 'MarkerSize', 8, 'LineWidth', 2);
        else
            plot(ax, j, n, 'kx', 'MarkerSize', 8, 'LineWidth', 1.5);
        end
    end
    set(ax, 'XTick', 1:numel(S.catalogue), 'XTickLabel', cellstr(S.catalogue), ...
        'XTickLabelRotation', 40, 'YTick', 1:nS, 'FontSize', 8, ...
        'TickLabelInterpreter', 'none');
    ylabel(ax, 'sırt bölgesi');
    title(ax, ['Soft katalog eşleştirme: her sırtta en düşük göreli maliyet ' ...
        '(beyaz daire = kabul, siyah x = fark 0.02''den küçük)']);
    saveFig(f, prefix, '12_catalogue_matching');
end
end

%% ------------------------------------------------------------------------
function drawLetters(ax, d, u)
% Boxes of all glyphs found; used ones (in a text line) green with label.
for k = 1:numel(d.ch)
    c = d.ch(k);
    pos = [c.x, c.y, c.w, c.h] / u;
    if d.used(k)
        rectangle(ax, 'Position', pos, 'EdgeColor', [0 0.8 0], 'LineWidth', 1);
        text(ax, pos(1) + pos(3) / 2, pos(2), c.c, 'Color', [0.85 0 0], ...
            'FontSize', 8, 'FontWeight', 'bold', 'HorizontalAlignment', 'center', ...
            'VerticalAlignment', 'bottom', 'Interpreter', 'none');
    else
        rectangle(ax, 'Position', pos, 'EdgeColor', [1 0.85 0], 'LineWidth', 0.8);
    end
end
end

%% ------------------------------------------------------------------------
function drawTemplates(S, prefix)
opt = S.opt; N = opt.N;
nC = numel(opt.chars); nW = numel(opt.weights); nQ = numel(opt.squeeze);
idx = @(fi, wi, ci, qi) (((fi - 1) * nW + (wi - 1)) * nC + (ci - 1)) * nQ + qi;
tile = @(k) 1 - mat2gray(reshape(S.T(k, :), N, N));
pad = 3;

% All characters, first font, normal weight, normal width
cols = 16; rws = ceil(nC / cols);
A = ones(rws * (N + pad) + pad, cols * (N + pad) + pad);
for ci = 1:nC
    r = floor((ci - 1) / cols); c = mod(ci - 1, cols);
    A(pad + r * (N + pad) + (1:N), pad + c * (N + pad) + (1:N)) = tile(idx(1, 1, ci, 1));
end
% A few letters in every font, weight and width
pick = find(ismember(opt.chars, 'aRg5'));
B = ones(numel(opt.fonts) * nW * (N + pad) + pad, numel(pick) * nQ * (N + pad) + pad);
for fi = 1:numel(opt.fonts)
    for wi = 1:nW
        r = (fi - 1) * nW + wi - 1;
        for pc = 1:numel(pick)
            for qi = 1:nQ
                c = (pc - 1) * nQ + qi - 1;
                B(pad + r * (N + pad) + (1:N), pad + c * (N + pad) + (1:N)) = ...
                    tile(idx(fi, wi, pick(pc), qi));
            end
        end
    end
end
f = newFig(1400, 900);
tl = tiledlayout(f, 1, 2, 'TileSpacing', 'compact', 'Padding', 'compact');
ax = nexttile(tl); imshow(A, 'Parent', ax);
title(ax, sprintf('Tüm %d karakter (%s, normal), %dx%d', nC, opt.fonts{1}, N, N));
ax = nexttile(tl); imshow(B, 'Parent', ax);
title(ax, sprintf('R, a, g, 5: %d font x %d kalınlık (satırlar), %d genişlik (sütunlar)', ...
    numel(opt.fonts), nW, nQ));
exportgraphics(f, [prefix '.png'], 'Resolution', 120);
close(f);
end

%% ------------------------------------------------------------------------
%  Helpers
%  ------------------------------------------------------------------------
function f = newFig(w, h)
f = figure('Visible', 'off', 'Color', 'w', 'Position', [20 20 w h]);
try
    theme(f, 'light');
catch
end
end

function saveFig(f, prefix, name)
exportgraphics(f, [prefix '_' name '.png'], 'Resolution', 120);
close(f);
end

function runs = findRuns(on, minLen)
% Runs of true values that are at least minLen long: [start stop].
d = diff([false; on(:); false]);
starts = find(d == 1);
stops  = find(d == -1) - 1;
keep = (stops - starts + 1) >= minLen;
runs = [starts(keep), stops(keep)];
end

%% ------------------------------------------------------------------------
%  Copies of spine_ocr.m local functions (same code, for drawing only)
%  ------------------------------------------------------------------------
function C = straightenSpine(I, q)
w = round(mean([norm(q(2,:) - q(1,:)), norm(q(3,:) - q(4,:))]));
h = round(mean([norm(q(4,:) - q(1,:)), norm(q(3,:) - q(2,:))]));
tf = fitgeotform2d(q, [1 1; w 1; w h; 1 h], 'projective');
C = imwarp(I, tf, 'OutputView', imref2d([h w]));
end

function v = glyphVector(B, N)
[r, c] = find(B);
B = B(min(r):max(r), min(c):max(c));
[h, w] = size(B);
s = max(h, w);
P = false(s);
P(floor((s - h)/2) + (1:h), floor((s - w)/2) + (1:w)) = B;
v = imresize(double(P), [N N], 'bilinear');
v = v(:) - mean(v(:));
nv = norm(v);
if nv > 0, v = v / nv; end
end

function D = readTextDetail(R, T, label, tClass, opt)
% Same steps as readText in spine_ocr.m. Also returns the enlarged image,
% the two binary masks, every glyph found and which glyphs form the text.
R = imresize(R, opt.upscale, 'bicubic');
[H, ~] = size(R);
minH = opt.minH * opt.upscale;
nClass = max(tClass);
ch = struct('x', {}, 'y', {}, 'w', {}, 'h', {}, 'c', {}, 's', {}, 'v', {});
masks = cell(1, 2);
pols = ["dark", "bright"];
for ip = 1:2
    pol = pols(ip);
    B = imbinarize(R, 'adaptive', 'ForegroundPolarity', pol, ...
                   'Sensitivity', opt.sens);
    if pol == "dark", F = ~B; else, F = B; end
    if opt.closeR > 0
        F = imclose(F, strel('disk', opt.closeR, 0));
    end
    F = imclearborder(F);
    masks{ip} = F;
    st = regionprops(F, 'BoundingBox', 'Image');
    for k = 1:numel(st)
        bb = st(k).BoundingBox;
        w = bb(3); h = bb(4);
        if h < minH || h > opt.maxHFrac * H || w > 1.6 * h
            continue;
        end
        s = T * glyphVector(st(k).Image, opt.N);
        [smax, j] = max(s);
        if smax >= opt.minScore
            v = accumarray(tClass, s, [nClass 1], @max).';
            ch(end+1) = struct('x', bb(1), 'y', bb(2), 'w', w, 'h', h, ...
                               'c', label(j), 's', smax, 'v', v); %#ok<AGROW>
        end
    end
end
ch = removeOverlaps(ch);

lineIdx = {};
if ~isempty(ch)
    [~, ord] = sort([ch.y] + [ch.h] / 2);
    ch = ch(ord);
    lineY = []; lineH = [];
    for k = 1:numel(ch)
        yc = ch(k).y + ch(k).h / 2;
        j = find(abs(yc - lineY) < 0.4 * lineH & ...
                 ch(k).h ./ lineH > 0.5 & ch(k).h ./ lineH < 2, 1);
        if isempty(j)
            lineIdx{end+1} = k; %#ok<AGROW>
            lineY(end+1) = yc; lineH(end+1) = ch(k).h; %#ok<AGROW>
        else
            lineIdx{j}(end+1) = k;
            L = ch(lineIdx{j});
            lineY(j) = mean([L.y] + [L.h] / 2);
            lineH(j) = median([L.h]);
        end
    end
end

parts = strings(0); total = 0; ys = []; Sparts = {};
used = false(1, numel(ch));
for j = 1:numel(lineIdx)
    idx = lineIdx{j};
    if numel(idx) < opt.minLine, continue; end
    L = ch(idx);
    [~, ord] = sort([L.x]);
    L = L(ord);
    used(idx) = true;
    hMed = median([L.h]);
    s = L(1).c;
    for k = 2:numel(L)
        gap = L(k).x - (L(k-1).x + L(k-1).w);
        if gap > 0.5 * hMed, s = [s ' ']; end %#ok<AGROW>
        s = [s L(k).c]; %#ok<AGROW>
    end
    parts(end+1) = string(s); %#ok<AGROW>
    Sparts{end+1} = vertcat(L.v); %#ok<AGROW>
    ys(end+1) = mean([L.y]); %#ok<AGROW>
    total = total + sum([L.s]);
end
[~, ord] = sort(ys);
D.txt = strjoin(parts(ord), " / ");
D.total = total;
D.Sg = vertcat(Sparts{ord});
if isempty(D.Sg), D.Sg = zeros(0, nClass); end
D.R = R; D.masks = masks; D.ch = ch; D.used = used;
end

function ch = removeOverlaps(ch)
if isempty(ch), return; end
[~, ord] = sort([ch.s], 'descend');
ch = ch(ord);
keep = true(1, numel(ch));
for a = 1:numel(ch)
    if ~keep(a), continue; end
    for b = a + 1:numel(ch)
        if keep(b) && boxOverlap(ch(a), ch(b)) > 0.3
            keep(b) = false;
        end
    end
end
ch = ch(keep);
end

function r = boxOverlap(a, b)
iw = min(a.x + a.w, b.x + b.w) - max(a.x, b.x);
ih = min(a.y + a.h, b.y + b.h) - max(a.y, b.y);
r = max(iw, 0) * max(ih, 0) / min(a.w * a.h, b.w * b.h);
end
