// PixDrainPreprocess.js
//
// Safari runs this file in the page context before the action extension's
// user interface appears (see NSExtensionJavaScriptPreprocessingFile in the
// extension's Info.plist). It walks the DOM, collects every image URL the
// page references, and hands the list to the native side through
// the completion function of the object passed to run().
//
// Result shape (must stay plist-compatible):
//   { base: "https://example.com/page",
//     title: "Page title",
//     images: [ { url: "https://…", w: 800, h: 600, kind: "img" }, … ] }
//
// kind is one of: img, picture, input, background, link, meta.
// data: and blob: URLs are skipped: they cannot be re-fetched by the
// extension, and large data URIs would blow up the preprocessing payload.

var PixDrainPreprocess = function () {};

PixDrainPreprocess.prototype = {
    run: function (args) {
        var results = {
            base: window.location.href,
            title: document.title || "",
            images: collectImages()
        };
        args.completionFunction(results);
    },

    finalize: function (args) {
        // Nothing to clean up: the page is left untouched.
    }
};

function resolveURL(raw) {
    if (!raw) { return null; }
    var trimmed = String(raw).trim();
    if (!trimmed) { return null; }
    var lower = trimmed.toLowerCase();
    if (lower.indexOf("data:") === 0 || lower.indexOf("blob:") === 0 ||
        lower.indexOf("javascript:") === 0) {
        return null;
    }
    try {
        return new URL(trimmed, document.baseURI || window.location.href).href;
    } catch (e) {
        return null;
    }
}

// Returns the URL of the largest candidate in a srcset string, or null.
// Prefers width descriptors ("800w"), falls back to density ("2x").
function largestFromSrcset(srcset) {
    if (!srcset) { return null; }
    var best = null;
    var bestWidth = -1;
    var bestDensity = -1;
    var candidates = String(srcset).split(",");
    for (var i = 0; i < candidates.length; i++) {
        var part = candidates[i].trim();
        if (!part) { continue; }
        var tokens = part.split(/\s+/);
        var url = tokens[0];
        var width = 0;
        var density = 0;
        if (tokens.length > 1) {
            var desc = tokens[tokens.length - 1];
            var last = desc.slice(-1);
            if (last === "w") {
                width = parseFloat(desc) || 0;
            } else if (last === "x") {
                density = parseFloat(desc) || 0;
            }
        }
        if (width > bestWidth || (width === bestWidth && density > bestDensity)) {
            bestWidth = width;
            bestDensity = density;
            best = url;
        }
    }
    return best;
}

function collectImages() {
    var byURL = {};
    var order = [];

    function add(rawURL, w, h, kind) {
        var resolved = resolveURL(rawURL);
        if (!resolved) { return; }
        var existing = byURL[resolved];
        if (existing) {
            // Same file referenced twice: keep the best size information.
            if ((w || 0) > existing.w) { existing.w = w || 0; }
            if ((h || 0) > existing.h) { existing.h = h || 0; }
            return;
        }
        var entry = { url: resolved, w: w || 0, h: h || 0, kind: kind };
        byURL[resolved] = entry;
        order.push(entry);
    }

    // <img>: prefer the largest srcset candidate, then the already-loaded
    // URL, then the plain attributes used by lazy-loading libraries.
    var imgs = document.querySelectorAll("img");
    for (var i = 0; i < imgs.length; i++) {
        var img = imgs[i];
        var url = largestFromSrcset(img.getAttribute("srcset")) ||
                  img.currentSrc ||
                  img.getAttribute("src") ||
                  img.getAttribute("data-src") ||
                  img.getAttribute("data-original") ||
                  img.getAttribute("data-lazy-src");
        add(url, img.naturalWidth || 0, img.naturalHeight || 0, "img");
    }

    // <picture><source srcset="…">
    var sources = document.querySelectorAll("picture source[srcset]");
    for (var j = 0; j < sources.length; j++) {
        add(largestFromSrcset(sources[j].getAttribute("srcset")), 0, 0, "picture");
    }

    // <input type="image" src="…">
    var inputs = document.querySelectorAll('input[type="image"]');
    for (var k = 0; k < inputs.length; k++) {
        add(inputs[k].getAttribute("src"), 0, 0, "input");
    }

    // CSS background-image URLs from computed styles (deduplicated by add()).
    var all = document.querySelectorAll("*");
    var bgPattern = /url\(\s*(?:"([^"]*)"|'([^']*)'|([^)]*))\)/g;
    for (var m = 0; m < all.length; m++) {
        var style = window.getComputedStyle(all[m]);
        if (!style) { continue; }
        var bg = style.getPropertyValue("background-image");
        if (!bg || bg === "none") { continue; }
        var match;
        bgPattern.lastIndex = 0;
        while ((match = bgPattern.exec(bg)) !== null) {
            add(match[1] || match[2] || match[3], 0, 0, "background");
        }
    }

    // Anchors that link straight to an image file.
    var imageExt = /\.(jpe?g|png|gif|webp|avif|svg|bmp|ico)(\?|#|$)/i;
    var anchors = document.querySelectorAll("a[href]");
    for (var n = 0; n < anchors.length; n++) {
        var href = anchors[n].getAttribute("href");
        if (href && imageExt.test(href)) {
            add(href, 0, 0, "link");
        }
    }

    // Social-card images.
    var metas = document.querySelectorAll(
        'meta[property="og:image"], meta[property="og:image:url"], ' +
        'meta[name="twitter:image"], meta[name="twitter:image:src"]'
    );
    for (var p = 0; p < metas.length; p++) {
        add(metas[p].getAttribute("content"), 0, 0, "meta");
    }

    return order;
}

var ExtensionPreprocessingJS = new PixDrainPreprocess();
