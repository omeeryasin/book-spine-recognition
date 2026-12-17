%% Book spine segmentation
% Pipeline (proposal, steps 1-2):
%   1. Pre-processing: downscale, median filter, contrast equalization
%   2. Shelf rows: long horizontal edges (shelf boards) split the image
%   3. Vertical edge map per row: colour gradient, orientation filter,
%      non-maximum suppression + hysteresis, removal of short edges (text)
%   4. Hough transform restricted to near-vertical lines
%   5. Border selection: support check, non-maximum suppression,
%      no crossing lines, second pass in unusually wide gaps
%   6. Spine regions = quadrilaterals between neighbouring borders
%   7. Split check at full resolution: each region is straightened and
%      searched for a missed border between two similar books
%
% All lengths that depend on the scene are given relative to the shelf row
% height, so the same settings work for different photo resolutions.

clear; close all; clc;

%% 1. Settings
imageName = getenv('SPINE_IMAGE');   % optional: choose the photo from outside
if isempty(imageName), imageName = 'two_shelves_example.jpg'; end
imageFile = fullfile(fileparts(mfilename('fullpath')), imageName);

saveFigures = false;      % true: write figures to ./results
workWidth   = 1200;       % image is downscaled to this width (pixels)
medianSize  = 3;          % median filter size
gradSigma   = 1.5;        % Gaussian scale before the gradient
maxTilt     = 20;         % max deviation of a spine border from vertical (deg)

% Shelf rows
shelfMinLenFrac = 0.30;   % board edge length, fraction of image width
shelfProfThr    = 0.15;   % fraction of width covered by board edges
minRowFrac      = 0.20;   % min shelf-row height, fraction of image height
bandFrac        = 0.30;   % book band: rows with vertical-edge density
                          % above bandFrac * maximum density

% Vertical edge map
edgeHighPct  = 90;        % high hysteresis threshold (percentile of |grad|)
edgeLowRatio = 0.4;       % low threshold = edgeLowRatio * high threshold
minEdgeFrac  = 0.10;      % remove edge pieces shorter than this * rowH

% Hough and border selection
minSpineW    = 12;        % narrowest spine at working resolution (pixels)
maxPeaks     = 200;       % Hough peaks per row
peakFrac     = 0.20;      % min Hough votes, fraction of row height
fillGapFrac  = 0.06;      % gaps up to this * rowH are bridged along a line
strongFrac   = 0.40;      % border accepted directly if its run >= this * rowH
weakFrac     = 0.25;      % weaker borders accepted only inside wide gaps
gapFactor    = 1.5;       % "wide gap" = gapFactor * median spine width

% Split check at full resolution (step 7)
splitOpt.sigma   = 2.0;   % Gaussian scale, full-resolution pixels
splitOpt.maxTilt = 6;     % tilt of a missed border inside the crop (deg)
splitOpt.edgePct = 50;    % edge threshold: percentile of |grad| in the crop
splitOpt.runFrac = 0.60;  % accept a line supported over >= this * crop height
splitMaxDepth    = 2;     % a region is split at most this many times

%% 2. Pre-processing
I = imread(imageFile);
if size(I, 3) == 1
    I = repmat(I, [1 1 3]);
end
[fullH, fullW, ~] = size(I);

scale = workWidth / fullW;
Is = im2double(imresize(I, scale));
[H, W, ~] = size(Is);

% Median filter removes small specks (print texture, JPEG noise).
for c = 1:3
    Is(:,:,c) = medfilt2(Is(:,:,c), [medianSize medianSize], 'symmetric');
end

% Contrast-limited histogram equalization on lightness only, so the colours
% stay the same but dark-on-dark borders (two black books) become visible.
Lab = rgb2lab(Is);
Lab(:,:,1) = 100 * adapthisteq(Lab(:,:,1) / 100);
Ie = min(max(lab2rgb(Lab), 0), 1);

% Colour gradient: for each pixel take the channel with the strongest
% gradient. Grayscale loses borders between books of equal brightness
% but different colour (e.g. red next to orange).
[gx, gy, mag] = colorGradient(Ie, gradSigma);

%% 3. Shelf rows from long horizontal edges
horiz = abs(gy) > 2 * abs(gx) & mag > prctile(mag(:), 80);
horiz = imdilate(horiz, strel('line', 7, 90));   % tolerate slight tilt
horiz = imopen(horiz, strel('line', round(shelfMinLenFrac * W), 0));
boardProfile = sum(horiz, 2) / W;

rows = findShelfRows(boardProfile > shelfProfThr, round(minRowFrac * H));
if isempty(rows)
    rows = [1 H];
end
nRows = size(rows, 1);

%% 4-5. Per row: vertical edges, Hough, border selection
edgeRaw  = false(H, W);   % edges before removing short pieces (display)
edgeMap  = false(H, W);   % edges used by Hough
allCands = {};            % every Hough line that passed the support check
borders  = cell(nRows, 1);

for k = 1:nRows
    % A shelf row also contains wall above the books and the shelf board
    % below them. Trim it to the band where long vertical edges are dense:
    % that is where the spines are.
    r1 = rows(k, 1);
    r2 = rows(k, 2);
    E0 = verticalEdges(gx(r1:r2,:), gy(r1:r2,:), mag(r1:r2,:), maxTilt, ...
        edgeHighPct, edgeLowRatio, round(minEdgeFrac * (r2 - r1 + 1)));
    [b1, b2] = bookBand(E0, bandFrac);
    rows(k,:) = [r1 + b1 - 1, r1 + b2 - 1];
    r1 = rows(k, 1);
    r2 = rows(k, 2);
    rowH = r2 - r1 + 1;

    [E, Eraw] = verticalEdges(gx(r1:r2,:), gy(r1:r2,:), mag(r1:r2,:), ...
        maxTilt, edgeHighPct, edgeLowRatio, round(minEdgeFrac * rowH));
    edgeRaw(r1:r2,:) = Eraw;
    edgeMap(r1:r2,:) = E;

    % Hough transform only over near-vertical directions, so every peak is
    % a border candidate. Theta = 0 means a vertical line.
    [HT, theta, rho] = hough(E, 'Theta', -maxTilt:0.5:maxTilt);
    nhood = [2*floor(minSpineW/2) + 1, 9];
    P = houghpeaks(HT, maxPeaks, ...
        'Threshold', ceil(peakFrac * rowH), 'NHoodSize', nhood);

    cands = lineSupport(E, theta(P(:,2)), rho(P(:,1)), ...
                        round(fillGapFrac * rowH));
    cands = cands([cands.run] >= weakFrac * rowH);

    sel = selectBorders(cands, rowH, minSpineW, strongFrac, gapFactor);

    % Shift to image coordinates (row offset).
    for j = 1:numel(cands), cands(j).y = cands(j).y + r1 - 1; end
    for j = 1:numel(sel),   sel(j).y   = sel(j).y   + r1 - 1; end
    allCands{end+1} = cands; %#ok<SAGROW>
    borders{k} = sel;
end
allCands = [allCands{:}];

%% 6. Spine regions between neighbouring borders
% Each spine is a quadrilateral; polygons are stored in FULL-resolution
% coordinates for the next steps (cropping, rotation, OCR, IoU).
% Polygon corners are ordered top-left, top-right, bottom-right, bottom-left.
spines = struct('row', {}, 'polygon', {});

for k = 1:nRows
    b = borders{k};
    for j = 1:numel(b) - 1
        xs = [b(j).x(1), b(j+1).x(1), b(j+1).x(2), b(j).x(2)];
        ys = [b(j).y(1), b(j+1).y(1), b(j+1).y(2), b(j).y(2)];
        if min(xs(2) - xs(1), xs(3) - xs(4)) < minSpineW / 2
            continue;   % degenerate region
        end
        n = numel(spines) + 1;
        spines(n).row = k;
        spines(n).polygon = [xs(:), ys(:)] / scale;
    end
end
nBefore = numel(spines);

%% 7. Split check at full resolution
% Two thin books of similar colour are often merged into one region: at
% the working resolution the gap between them is 1-2 pixels and too weak.
% At full resolution it is 4-8 pixels wide. Every region is straightened
% from the ORIGINAL image and searched for a long near-vertical line inside
% it. (Width alone is not a good trigger: three thin books together can be
% as wide as one normal book.)
minSpineWFull = minSpineW / scale;
splitLines = zeros(0, 4);              % [x1 y1 x2 y2], full resolution
checked = spines([]);

for k = 1:nRows
    stack = spines([spines.row] == k);
    depth = zeros(1, numel(stack));
    i = 1;
    while i <= numel(stack)
        s = stack(i);
        if depth(i) < splitMaxDepth
            [ok, sA, sB, seg] = trySplit(I, s, minSpineWFull, splitOpt);
            if ok
                % Check both halves again: a region may hold three books.
                % A half may also be a thin sliver of a neighbouring book
                % (its page edges). Width cannot separate those from real
                % thin books, so they are kept here and must be rejected
                % later, when no text is found in them.
                stack = [stack, sA, sB]; %#ok<AGROW>
                depth = [depth, depth(i) + 1, depth(i) + 1]; %#ok<AGROW>
                splitLines(end+1, :) = seg; %#ok<AGROW>
                i = i + 1;
                continue;
            end
        end
        checked(end+1) = s; %#ok<SAGROW>
        i = i + 1;
    end
end

% Order the spines by shelf row, then left to right.
cx = arrayfun(@(s) mean(s.polygon(:, 1)), checked);
[~, order] = sortrows([[checked.row].', cx(:)]);
spines = checked(order);

% Label images (0 = background, n = spine n).
spineLabelsWork = zeros(H, W);
for n = 1:numel(spines)
    p = spines(n).polygon * scale;
    spineLabelsWork(poly2mask(p(:,1), p(:,2), H, W)) = n;
end
spineLabels = imresize(spineLabelsWork, [fullH fullW], 'nearest');

fprintf(['%d shelf row(s), %d Hough candidates, %d borders, ' ...
         '%d regions -> %d splits -> %d spines\n'], ...
    nRows, numel(allCands), sum(cellfun(@numel, borders)), ...
    nBefore, size(splitLines, 1), numel(spines));

%% Display
if saveFigures
    outDir = fullfile(fileparts(mfilename('fullpath')), 'results');
    if ~exist(outDir, 'dir'), mkdir(outDir); end
end

% Shelf rows
f1 = figure('Name', 'Shelf rows', 'Color', 'w');
subplot(1, 2, 1);
imshow(Ie); hold on;
for k = 1:nRows
    rectangle('Position', [1, rows(k,1), W - 1, rows(k,2) - rows(k,1)], ...
              'EdgeColor', 'c', 'LineWidth', 2);
end
title(sprintf('Shelf rows: %d', nRows)); hold off;
subplot(1, 2, 2);
plot(boardProfile, 1:H); set(gca, 'YDir', 'reverse'); axis tight;
xline(shelfProfThr, 'r--');
xlabel('fraction of width'); ylabel('image row');
title('Long horizontal edge profile');

% Edge maps
f2 = figure('Name', 'Vertical edge maps', 'Color', 'w');
subplot(1, 2, 1); imshow(edgeRaw);
title('Vertical edges (orientation + NMS + hysteresis)');
subplot(1, 2, 2); imshow(edgeMap);
title('After removing short edges (text)');
linkaxes(findall(f2, 'Type', 'axes'), 'xy');

% Lines and spines
f3 = figure('Name', 'Spine borders', 'Color', 'w');
subplot(1, 2, 1);
imshow(Ie); hold on;
for j = 1:numel(allCands)
    plot(allCands(j).x, allCands(j).y, 'y-', 'LineWidth', 1);
end
title(sprintf('Hough candidates: %d', numel(allCands))); hold off;

subplot(1, 2, 2);
imshow(labeloverlay(Ie, spineLabelsWork, 'Transparency', 0.6, ...
       'Colormap', lines(max(numel(spines), 1)))); hold on;
for k = 1:nRows
    for j = 1:numel(borders{k})
        plot(borders{k}(j).x, borders{k}(j).y, 'r-', 'LineWidth', 1.5);
    end
end
for j = 1:size(splitLines, 1)          % borders found by the split check
    plot(splitLines(j, [1 3]) * scale, splitLines(j, [2 4]) * scale, ...
         'c-', 'LineWidth', 1.5);
end
title(sprintf('Borders: %d (red) + %d splits (cyan), spines: %d', ...
      sum(cellfun(@numel, borders)), size(splitLines, 1), ...
      numel(spines))); hold off;
linkaxes(findall(f3, 'Type', 'axes'), 'xy');

if saveFigures
    [~, base] = fileparts(imageFile);
    exportgraphics(f1, fullfile(outDir, [base '_rows.png']), 'Resolution', 150);
    exportgraphics(f2, fullfile(outDir, [base '_edges.png']), 'Resolution', 150);
    exportgraphics(f3, fullfile(outDir, [base '_spines.png']), 'Resolution', 150);
end

%% ------------------------------------------------------------------------
%  Local functions
%  ------------------------------------------------------------------------

function [gx, gy, mag] = colorGradient(Irgb, sigma)
% Sobel gradient of each colour channel; keep the strongest channel.
[h, w, ~] = size(Irgb);
gx = zeros(h, w); gy = zeros(h, w); mag = zeros(h, w);
for c = 1:size(Irgb, 3)
    ch = imgaussfilt(Irgb(:,:,c), sigma, 'Padding', 'replicate');
    [cx, cy] = imgradientxy(ch, 'sobel');
    cm = hypot(cx, cy);
    s = cm > mag;
    gx(s) = cx(s); gy(s) = cy(s); mag(s) = cm(s);
end
end

function rows = findShelfRows(isBoard, minRowH)
% Shelf rows are the runs of image rows that are NOT shelf boards and are
% tall enough to hold books.
d = diff([false; ~isBoard(:); false]);   % runs of non-board rows
starts = find(d == 1);
stops  = find(d == -1) - 1;
keep = (stops - starts + 1) >= minRowH;
rows = [starts(keep), stops(keep)];
end

function [b1, b2] = bookBand(E, bandFrac)
% Rows of E (one shelf row) where vertical edges are dense. Returns the
% first and last row of the strongest such band.
h = size(E, 1);
v = movmean(sum(E, 2), max(3, round(0.05 * h)));
on = v > bandFrac * max(v);
d = diff([false; on; false]);
starts = find(d == 1);
stops  = find(d == -1) - 1;
if isempty(starts)
    b1 = 1; b2 = h; return;
end
mass = arrayfun(@(i) sum(v(starts(i):stops(i))), 1:numel(starts));
[~, best] = max(mass);
margin = round(0.02 * h);
b1 = max(1, starts(best) - margin);
b2 = min(h, stops(best) + margin);
end

function [E, Eraw] = verticalEdges(gx, gy, mag, maxTilt, highPct, ...
                                   lowRatio, minLen)
% Canny-like edge detector that only keeps near-vertical edges.
% Near-vertical edge  <=>  gradient direction close to horizontal.
isVert = abs(gy) <= tand(maxTilt) * abs(gx);

% Non-maximum suppression across the edge (along x).
left  = [mag(:,1), mag(:,1:end-1)];
right = [mag(:,2:end), mag(:,end)];
isMax = mag >= left & mag > right;

high = prctile(mag(isVert), highPct);
low  = lowRatio * high;
weak   = isVert & isMax & mag > low;
strong = weak & mag > high;
Eraw = imreconstruct(strong, weak, 8);   % hysteresis

% Spine text is printed along the spine, so letters also give vertical
% edges, but only short ones. Bridge 1-2 pixel breaks, then drop every
% connected piece whose vertical extent is short.
Ec = imclose(Eraw, strel('line', 3, 90)) & imdilate(Eraw, ones(3));
cc = bwconncomp(Ec, 8);
stats = regionprops(cc, 'BoundingBox');
bb = reshape([stats.BoundingBox], 4, []).';
keep = false(cc.NumObjects, 1);
if ~isempty(bb)
    keep = bb(:, 4) >= minLen;
end
E = Eraw & ismember(labelmatrix(cc), find(keep));
end

function cands = lineSupport(E, thetas, rhos, maxGap)
% For each Hough line, measure how much of the row height it is supported
% by edge pixels (within +/-1 pixel), allowing gaps up to maxGap.
% Returns the line end points at the top and bottom of the row.
[h, w] = size(E);
Ed = imdilate(E, ones(1, 3));
y = (1:h).';
cands = struct('x', {}, 'y', {}, 'run', {}, 'support', {}, 'xm', {});
for i = 1:numel(thetas)
    % MATLAB hough uses zero-based coordinates: rho = x cos(t) + y sin(t)
    t = thetas(i);
    x = (rhos(i) - (y - 1) * sind(t)) / cosd(t) + 1;
    xi = round(x);
    inside = xi >= 1 & xi <= w;
    on = false(h, 1);
    on(inside) = Ed(sub2ind([h w], y(inside), xi(inside)));

    % Longest run of "on" after closing gaps up to maxGap.
    onFilled = imclose(on, ones(2 * maxGap + 1, 1)) | on;
    d = diff([false; onFilled; false]);
    runLen = find(d == -1) - find(d == 1);
    if isempty(runLen), continue; end

    n = numel(cands) + 1;
    cands(n).x = [x(1), x(end)];
    cands(n).y = [1, h];
    cands(n).run = max(runLen);
    cands(n).support = mean(on);
    cands(n).xm = x(round(h / 2));
end
end

function sel = selectBorders(cands, rowH, minW, strongFrac, gapFactor)
% Greedy selection of spine borders.
% Pass 1: strong lines, best first, that are not too close to or crossing
%         an already accepted line.
% Pass 2: weaker lines, but only inside gaps much wider than a typical
%         spine (a missed border between two similar books).
sel = cands([]);
if isempty(cands), return; end
[~, order] = sort([cands.run], 'descend');
cands = cands(order);

isStrong = [cands.run] >= strongFrac * rowH;
for i = find(isStrong)
    if compatible(cands(i), sel, minW)
        sel(end+1) = cands(i); %#ok<AGROW>
    end
end

for i = find(~isStrong)
    if numel(sel) < 2, break; end
    xm = sort([sel.xm]);
    medW = median(diff(xm));
    left  = xm(find(xm < cands(i).xm, 1, 'last'));
    right = xm(find(xm > cands(i).xm, 1, 'first'));
    if isempty(left) || isempty(right), continue; end
    if right - left > gapFactor * medW && compatible(cands(i), sel, minW)
        sel(end+1) = cands(i); %#ok<AGROW>
    end
end

[~, order] = sort([sel.xm]);
sel = sel(order);
end

function w = spineWidth(s)
% Mean of the top and bottom widths of a spine polygon.
q = s.polygon;
w = mean([norm(q(2,:) - q(1,:)), norm(q(3,:) - q(4,:))]);
end

function [ok, sA, sB, seg] = trySplit(I, s, minW, p)
% Look for a missed border inside one spine region at full resolution.
% The region is straightened so that its own borders are the left and
% right edges of the crop; a missed border is then a near-vertical line.
ok = false; sA = s; sB = s; seg = [];
q = s.polygon;
w = round(spineWidth(s));
h = round(mean([norm(q(4,:) - q(1,:)), norm(q(3,:) - q(2,:))]));
if w < 2 * minW, return; end          % too narrow to hold two books

tf = fitgeotform2d(q, [1 1; w 1; w h; 1 h], 'projective');
C = im2double(imwarp(I, tf, 'OutputView', imref2d([h w])));

% Edge map: same gradient, orientation test and non-maximum suppression as
% in step 5, but with a LOW threshold and no hysteresis. The border between
% two dark books is weak; a high threshold would be set by the bright
% stickers and text in the crop and lose it. Weak edges are allowed here
% because the test below asks for one line along most of the spine, which
% scattered weak edges and text do not give.
[gx, gy, mag] = colorGradient(C, p.sigma);
isVert = abs(gy) <= tand(p.maxTilt) * abs(gx);
left  = [mag(:,1), mag(:,1:end-1)];
right = [mag(:,2:end), mag(:,end)];
E = isVert & mag >= left & mag > right & mag > prctile(mag(:), p.edgePct);

% Hough over small tilts; a border must be supported along most of the
% crop height.
[HT, th, rh] = hough(E, 'Theta', -p.maxTilt:0.5:p.maxTilt);
P = houghpeaks(HT, 20, 'Threshold', ceil(0.2 * h), ...
               'NHoodSize', [2*floor(minW/4) + 1, 5]);
if isempty(P), return; end
c = lineSupport(E, th(P(:,2)), rh(P(:,1)), round(0.03 * h));
if isempty(c), return; end

% Both parts must be at least 0.6 x the narrowest spine wide, so the
% region's own borders (the crop edges) are never chosen.
margin = 0.6 * minW;
inside = arrayfun(@(t) min([t.x, t.xm]) >= margin && ...
                       max([t.x, t.xm]) <= w - margin, c);
c = c(inside & [c.run] >= p.runFrac * h);
if isempty(c), return; end
[~, best] = max([c.run]);

% Map the line back to full-resolution image coordinates and cut.
pts = transformPointsInverse(tf, [c(best).x(1), 1; c(best).x(2), h]);
sA.polygon = [q(1,:); pts(1,:); pts(2,:); q(4,:)];
sB.polygon = [pts(1,:); q(2,:); q(3,:); pts(2,:)];
seg = [pts(1,:), pts(2,:)];
ok = true;
end

function ok = compatible(c, sel, minW)
% A new border must keep at least minW distance from every accepted border
% at the top, middle and bottom of the row, and must not cross it.
ok = true;
for j = 1:numel(sel)
    dTop = c.x(1) - sel(j).x(1);
    dBot = c.x(2) - sel(j).x(2);
    dMid = c.xm  - sel(j).xm;
    if min(abs([dTop dBot dMid])) < minW || sign(dTop) ~= sign(dBot)
        ok = false;
        return;
    end
end
end
