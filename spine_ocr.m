%% Spine OCR: text detection, character recognition, catalogue matching
% Proposal steps 3-5, run on the spine regions found by term_project.m.
%   3. Text detection: each spine is cut from the ORIGINAL photo,
%      straightened and turned so its text is horizontal, then binarized
%      (adaptive threshold, for dark and for bright text). Connected
%      components of letter size are grouped into text lines.
%   4. Character recognition: each component is compared by normalized
%      cross-correlation (NCC) with templates of A-Z, a-z and 0-9 rendered
%      in Arial, Times New Roman and Courier New (regular and bold). These
%      are metrically the same as the Liberation fonts named in the proposal.
%   5. Catalogue matching: the text of a spine is assigned to the title with
%      the smallest Levenshtein distance. The title is matched as an
%      approximate SUBSTRING, because a spine also carries the author, the
%      publisher and the call number.
%      Catalogue-guided (soft) version: instead of only the best letter,
%      every glyph keeps its NCC with every letter class. Each title+author
%      is aligned with this score table (cost 1 - NCC per letter), relative
%      to the title's median cost over all spines; the best title must beat
%      the second by a margin, otherwise the region gets no book.
% Both reading directions are tried; the one with the higher total NCC
% score is kept.

run(fullfile(fileparts(mfilename('fullpath')), 'term_project.m'));

%% Settings
projDir    = fileparts(mfilename('fullpath'));
labelsFile = fullfile(projDir, 'two_shelves_titles.csv');  % true titles

opt.fonts    = {'Arial', 'Times New Roman', 'Courier New'};
opt.weights  = {'normal', 'bold'};
opt.chars    = ['A':'Z', 'a':'z', '0':'9'];
opt.N        = 32;     % characters and templates are compared at N x N
opt.sens     = 0.45;   % adaptive threshold sensitivity
opt.minH     = 12;     % smallest character height (full-resolution px)
opt.maxHFrac = 0.8;    % largest character height, fraction of spine width
opt.minScore = 0.55;   % reject a component whose best NCC is below this
opt.squeeze  = [1 0.8 0.6]; % template widths: normal and condensed
opt.upscale  = 2;      % spine image enlarged before binarization
opt.closeR   = 0;      % closing radius (px, after upscaling); 0 = off.
                       % Tested: radius 1 glues neighbouring letters and
                       % lowers the result (21 -> 24 books without it).
opt.minLine  = 3;      % a text line needs at least this many characters
maxMatchDist = 0.40;   % hard catalogue match: max distance / title length
softGap      = 0.5;    % soft match: cost of skipping a glyph or a letter
minMargin    = 0.02;   % soft match: best title must beat the 2nd by this

%% Character templates
[T, tLabel] = makeTemplates(opt);
fprintf('%d templates (%d characters x %d fonts x %d widths)\n', size(T, 1), ...
    numel(opt.chars), numel(opt.fonts) * numel(opt.weights), numel(opt.squeeze));

% Letter classes: templates that normText maps to the same symbol (e.g.
% 'I', 'i', 'l', '1' -> 'l'; 'A', 'a' -> 'a') form one class.
tNorm  = arrayfun(@(c) normText(c), tLabel);
classes = unique(tNorm);
[~, tClass] = ismember(tNorm, classes);
tClass = tClass(:);

%% 3-4. Read every spine
nS = numel(spines);
rots = [-1, 1];                            % both reading directions
ocrText  = strings(nS, 1);
ocrScore = zeros(nS, 1);
ocrChars = zeros(nS, 1);
glyphs   = cell(nS, numel(rots));          % class scores per glyph
for n = 1:nS
    G = rgb2gray(straightenSpine(I, spines(n).polygon));
    best = -inf;
    for r = 1:numel(rots)
        [txt, sc, nc, glyphs{n, r}] = readText(rot90(G, rots(r)), T, tLabel, tClass, opt);
        if sc > best
            best = sc; ocrText(n) = txt; ocrChars(n) = nc;
        end
    end
    ocrScore(n) = best;
end

%% 5. Catalogue matching (only where the true titles are known)
% Labels: <photo name>_titles.csv (two_shelves_titles.csv for the example).
[~, imgName] = fileparts(imageFile);
if ~strcmp(imgName, 'two_shelves_example')
    labelsFile = fullfile(projDir, [imgName '_titles.csv']);
end
outTag = strrep(imgName, '_example', '');
if isfile(labelsFile)
    lab = readtable(labelsFile, 'TextType', 'string', 'Encoding', 'UTF-8');
    lab.title  = fillmissing(lab.title, 'constant', "");
    lab.author = fillmissing(lab.author, 'constant', "");
    truth = arrayfun(@(t) strtrim(split(t, ';')), lab.title, ...
                     'UniformOutput', false);

    % Catalogue = every (title, author) pair. Short titles such as "Fima"
    % match noisy text by chance, so the author must be found as well:
    % distance = (title errors + author errors) / (title + author length).
    catalogue = strings(0); catAuthor = strings(0);
    for r = 1:height(lab)
        for t = truth{r}.'
            if t ~= "" && t ~= "?" && ~any(catalogue == t)
                catalogue(end+1) = t; catAuthor(end+1) = lab.author(r); %#ok<SAGROW>
            end
        end
    end
    catT = arrayfun(@normText, catalogue, 'UniformOutput', false);
    catA = arrayfun(@normText, catAuthor, 'UniformOutput', false);

    predicted = strings(nS, 1);
    dist = nan(nS, 1);
    for n = 1:nS
        t = normText(ocrText(n));
        d = cellfun(@(p, a) (substringDistance(p, t) + substringDistance(a, t)) ...
                    / (numel(p) + numel(a)), catT, catA);
        [dist(n), j] = min(d);
        if dist(n) <= maxMatchDist
            predicted(n) = catalogue(j);
        end
    end

    % Catalogue-guided (soft) matching: every title+author is aligned with
    % the glyph score table of each reading direction; the lowest cost wins.
    softPred = strings(nS, 1);
    softDist = nan(nS, 1);
    softAll  = nan(nS, numel(catalogue));
    for n = 1:nS
        for k = 1:numel(catalogue)
            dk = inf;
            for r = 1:numel(rots)
                Sg = glyphs{n, r};
                dk = min(dk, (softDistance(catT{k}, Sg, classes, softGap) + ...
                              softDistance(catA{k}, Sg, classes, softGap)) ...
                             / (numel(catT{k}) + numel(catA{k})));
            end
            softAll(n, k) = dk;
        end
    end
    % Short titles made of simple letters ("Fima") fit any noisy spine
    % cheaply. So each title's cost is compared with its typical (median)
    % cost over all spines of the photo: a title wins a spine only if it
    % fits THIS spine clearly better than it fits the others, and better
    % than the 2nd-best title by minMargin. Otherwise: no book found.
    rel = softAll - median(softAll, 1);
    [s, ord] = sort(rel, 2);
    for n = 1:nS
        softDist(n) = s(n, 1);
        if s(n, 2) - s(n, 1) >= minMargin
            softPred(n) = catalogue(ord(n, 1));
        end
    end

    % "?" in the labels: part of a book, or a book whose title cannot be
    % read in the photo. Such regions are left out of the scoring.
    skip   = cellfun(@(t) any(t == "?"), truth(1:nS));
    isBook = cellfun(@(t) any(t ~= ""), truth(1:nS)) & ~skip;
    isNon  = ~isBook & ~skip;
    isRight = @(pred) arrayfun(@(n) (isBook(n) && any(pred(n) == truth{n})) || ...
                                    (~isBook(n) && pred(n) == ""), (1:nS).');
    correct     = isRight(predicted);
    softCorrect = isRight(softPred);

    results = table((1:nS).', lab.title(1:nS), ocrText, predicted, ...
        round(dist, 2), correct, softPred, round(softDist, 3), softCorrect, ...
        'VariableNames', {'spine', 'trueTitle', 'ocrText', 'matchedTitle', ...
        'distance', 'correct', 'softTitle', 'softDistance', 'softCorrect'});
    disp(results);
    fprintf(['Hard (best letter per glyph): %d of %d books (%.0f %%), ' ...
             '%d wrong titles, %d of %d non-book regions rejected\n'], ...
        sum(correct & isBook), sum(isBook), 100 * mean(correct(isBook)), ...
        sum(isBook & ~correct & predicted ~= ""), sum(correct & isNon), sum(isNon));
    fprintf(['Soft (catalogue-guided):      %d of %d books (%.0f %%), ' ...
             '%d wrong titles, %d of %d non-book regions rejected\n'], ...
        sum(softCorrect & isBook), sum(isBook), 100 * mean(softCorrect(isBook)), ...
        sum(isBook & ~softCorrect & softPred ~= ""), sum(softCorrect & isNon), sum(isNon));
    save(fullfile(projDir, ['ocr_glyphs_' outTag '.mat']), 'glyphs', 'classes', ...
         'catalogue', 'catT', 'catA', 'truth', 'isBook', 'isNon', 'softAll');
    writetable(results, fullfile(projDir, ['ocr_results_' outTag '.csv']), ...
               'Encoding', 'UTF-8');
else
    results = table((1:nS).', ocrText, ocrScore, ...
        'VariableNames', {'spine', 'ocrText', 'score'});
    disp(results);
end

%% ------------------------------------------------------------------------
%  Local functions
%  ------------------------------------------------------------------------

function C = straightenSpine(I, q)
% Cut the quadrilateral q (TL, TR, BR, BL; full resolution) out of I and
% map it onto an upright rectangle.
w = round(mean([norm(q(2,:) - q(1,:)), norm(q(3,:) - q(4,:))]));
h = round(mean([norm(q(4,:) - q(1,:)), norm(q(3,:) - q(2,:))]));
tf = fitgeotform2d(q, [1 1; w 1; w h; 1 h], 'projective');
C = imwarp(I, tf, 'OutputView', imref2d([h w]));
end

function v = glyphVector(B, N)
% Crop a binary glyph to its bounding box, pad it to a square (keeping the
% aspect ratio), resize to N x N and normalize to zero mean, unit length.
% Then the dot product of two such vectors is their NCC.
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

function [T, label] = makeTemplates(opt)
% Render every character in every font and weight, black on white, and
% store its glyph vector as one row of T.
f = figure('Visible', 'off', 'Color', 'w', 'Position', [0 0 220 220]);
ax = axes(f, 'Position', [0 0 1 1]);
nT = numel(opt.chars) * numel(opt.fonts) * numel(opt.weights) * numel(opt.squeeze);
T = zeros(nT, opt.N^2);
label = blanks(nT);
k = 0;
for fi = 1:numel(opt.fonts)
    for wi = 1:numel(opt.weights)
        for ch = opt.chars
            cla(ax); axis(ax, 'off'); xlim(ax, [0 1]); ylim(ax, [0 1]);
            text(ax, 0.5, 0.5, ch, 'FontName', opt.fonts{fi}, ...
                 'FontWeight', opt.weights{wi}, 'FontSize', 100, ...
                 'HorizontalAlignment', 'center', 'Color', 'k');
            fr = getframe(f);
            B = rgb2gray(fr.cdata) < 128;
            [r, c] = find(B);
            B = B(min(r):max(r), min(c):max(c));
            % Condensed versions: the same glyph squeezed horizontally,
            % for the narrow display fonts common on spines.
            for sq = opt.squeeze
                Bs = imresize(double(B), [size(B, 1), max(1, round(sq * size(B, 2)))]) > 0.5;
                k = k + 1;
                T(k, :) = glyphVector(Bs, opt.N).';
                label(k) = ch;
            end
        end
    end
end
close(f);
end

function [txt, total, nChars, Sg] = readText(R, T, label, tClass, opt)
% Read the text of one spine image R (grayscale, text horizontal).
% Sg: one row per recognized glyph (reading order), one column per letter
% class, holding the glyph's best NCC with that class.
% Stroke repair: enlarge first (thin serif strokes get several pixels), then
% close small gaps so a letter's arms stay attached to its stem.
R = imresize(R, opt.upscale, 'bicubic');
[H, ~] = size(R);
minH = opt.minH * opt.upscale;
nClass = max(tClass);
ch = struct('x', {}, 'y', {}, 'w', {}, 'h', {}, 'c', {}, 's', {}, 'v', {});
for pol = ["dark", "bright"]
    B = imbinarize(R, 'adaptive', 'ForegroundPolarity', pol, ...
                   'Sensitivity', opt.sens);
    if pol == "dark", F = ~B; else, F = B; end
    if opt.closeR > 0
        F = imclose(F, strel('disk', opt.closeR, 0));
    end
    F = imclearborder(F);          % book edges and background touch the border
    st = regionprops(F, 'BoundingBox', 'Image');
    for k = 1:numel(st)
        bb = st(k).BoundingBox;
        w = bb(3); h = bb(4);
        if h < minH || h > opt.maxHFrac * H || w > 1.6 * h
            continue;              % not the size or shape of a letter
        end
        s = T * glyphVector(st(k).Image, opt.N);
        [smax, j] = max(s);
        if smax >= opt.minScore
            % Keep the score of EVERY letter class (best font), not only
            % the winner: used by the catalogue-guided matching.
            v = accumarray(tClass, s, [nClass 1], @max).';
            ch(end+1) = struct('x', bb(1), 'y', bb(2), 'w', w, 'h', h, ...
                               'c', label(j), 's', smax, 'v', v); %#ok<AGROW>
        end
    end
end
ch = removeOverlaps(ch);

% Group characters into text lines by their vertical centre and height.
lines = {};
if ~isempty(ch)
    [~, ord] = sort([ch.y] + [ch.h] / 2);
    ch = ch(ord);
    lineY = []; lineH = [];
    for k = 1:numel(ch)
        yc = ch(k).y + ch(k).h / 2;
        j = find(abs(yc - lineY) < 0.4 * lineH & ...
                 ch(k).h ./ lineH > 0.5 & ch(k).h ./ lineH < 2, 1);
        if isempty(j)
            lines{end+1} = ch(k); %#ok<AGROW>
            lineY(end+1) = yc; lineH(end+1) = ch(k).h; %#ok<AGROW>
        else
            lines{j}(end+1) = ch(k);
            lineY(j) = mean([lines{j}.y] + [lines{j}.h] / 2);
            lineH(j) = median([lines{j}.h]);
        end
    end
end

% Each line: characters left to right, a space at wide gaps.
parts = strings(0); total = 0; nChars = 0; ys = []; Sparts = {};
for j = 1:numel(lines)
    L = lines{j};
    if numel(L) < opt.minLine, continue; end
    [~, ord] = sort([L.x]);
    L = L(ord);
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
    nChars = nChars + numel(L);
end
[~, ord] = sort(ys);
txt = strjoin(parts(ord), " / ");
Sg = vertcat(Sparts{ord});
if isempty(Sg), Sg = zeros(0, nClass); end
end

function d = softDistance(p, Sg, cls, gap)
% Catalogue-guided matching: how well does the glyph sequence Sg fit the
% (normalized) word p? Same dynamic programming as substringDistance, but
% aligning title letter p(i) with glyph j costs 1 - NCC(glyph j, p(i))
% instead of 0 or 1, so a near-miss (E read as F, NCC 0.69 vs 0.71) costs
% almost nothing. Skipping a glyph or a title letter costs 'gap'. The
% title may start and end anywhere in the glyph sequence.
m = numel(p); n = size(Sg, 1);
c = zeros(m, n);
for i = 1:m
    k = find(cls == p(i), 1);
    if isempty(k), c(i, :) = 1; else, c(i, :) = 1 - Sg(:, k).'; end
end
D = zeros(m + 1, n + 1);
D(:, 1) = gap * (0:m).';
for i = 1:m
    for j = 1:n
        D(i+1, j+1) = min([D(i, j+1) + gap, D(i+1, j) + gap, D(i, j) + c(i, j)]);
    end
end
d = min(D(m + 1, :));
end

function ch = removeOverlaps(ch)
% The same letter can be found twice (e.g. once as a letter and once as
% the hole inside it): keep the better-scoring one of overlapping boxes.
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
% Intersection area divided by the smaller box area.
iw = min(a.x + a.w, b.x + b.w) - max(a.x, b.x);
ih = min(a.y + a.h, b.y + b.h) - max(a.y, b.y);
r = max(iw, 0) * max(ih, 0) / min(a.w * a.h, b.w * b.h);
end

function s = normText(s)
% Lower case, accents removed, letters and digits only. Characters that
% template matching often confuses are mapped to one symbol.
s = lower(char(s));
from = ['àáâäãèéêëìíîïòóôöõùúûüçñ' 'şğıİ'];   % second part: Turkish
to   = ['aaaaaeeeeiiiiooooouuuucn' 'sgii'];
for k = 1:numel(from)
    s(s == from(k)) = to(k);
end
s = s(isstrprop(s, 'alphanum') & s < 128);
s(s == '0') = 'o';
s(s == '1' | s == 'i') = 'l';
end

function d = substringDistance(p, t)
% Levenshtein distance between p and the best-matching substring of t
% (semi-global alignment: starting and ending anywhere in t is free).
m = numel(p); n = numel(t);
D = zeros(m + 1, n + 1);
D(:, 1) = (0:m).';
for i = 1:m
    for j = 1:n
        D(i+1, j+1) = min([D(i, j+1) + 1, D(i+1, j) + 1, ...
                           D(i, j) + (p(i) ~= t(j))]);
    end
end
d = min(D(m + 1, :));
end
