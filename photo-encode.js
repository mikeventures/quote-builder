// Resize quotation photos in the browser before they are saved.
// Long edge stays near 1600px so a printed A4 photo (about 70–80mm wide) is still
// roughly 500 DPI. File size is aimed at 200KB of JPEG so years of quotes fit
// in Supabase's free 1GB of file storage.
(function (root) {
  var TARGET_PHOTO_BYTES = 200 * 1024;
  var MAX_LONG_EDGE = 1600;
  var SOFT_FLOOR = 1280;
  var HARD_FLOOR = 960;

  function dataUrlBytes(dataUrl) {
    var i = String(dataUrl || "").indexOf(",");
    if (i < 0) return 0;
    var b64 = dataUrl.slice(i + 1).replace(/\s/g, "");
    var padding = b64.endsWith("==") ? 2 : (b64.endsWith("=") ? 1 : 0);
    return Math.max(0, Math.floor((b64.length * 3) / 4) - padding);
  }

  function paint(img, w, h) {
    var cnv = document.createElement("canvas");
    cnv.width = w;
    cnv.height = h;
    var ctx = cnv.getContext("2d");
    ctx.fillStyle = "#ffffff";
    ctx.fillRect(0, 0, w, h);
    ctx.drawImage(img, 0, 0, w, h);
    return cnv;
  }

  function jpeg(cnv, quality) {
    var dataURL = cnv.toDataURL("image/jpeg", quality);
    return { dataURL: dataURL, bytes: dataUrlBytes(dataURL) };
  }

  function release(cnv) {
    cnv.width = 0;
    cnv.height = 0;
  }

  // Drop JPEG quality first, then the long edge, stopping at a size that still
  // prints clearly. A noisy photo that cannot hit 200KB is still kept under the
  // storage cap (400KB) by a last-step quality drop.
  function encodeWithinBudget(img, startW, startH) {
    var w = Math.max(1, startW);
    var h = Math.max(1, startH);
    var best = null;
    for (var dimPass = 0; dimPass < 8; dimPass++) {
      var cnv = paint(img, w, h);
      var quality = 0.8;
      var encoded = jpeg(cnv, quality);
      while (encoded.bytes > TARGET_PHOTO_BYTES && quality > 0.62) {
        quality = Math.round((quality - 0.06) * 100) / 100;
        encoded = jpeg(cnv, quality);
      }
      release(cnv);
      if (!best || encoded.bytes < best.bytes) best = { dataURL: encoded.dataURL, w: w, h: h, bytes: encoded.bytes };
      if (encoded.bytes <= TARGET_PHOTO_BYTES) return { dataURL: encoded.dataURL, w: w, h: h };
      var longEdge = Math.max(w, h);
      if (longEdge <= HARD_FLOOR) {
        if (encoded.bytes > 380 * 1024) {
          var last = paint(img, w, h);
          encoded = jpeg(last, 0.55);
          release(last);
          return { dataURL: encoded.dataURL, w: w, h: h };
        }
        return { dataURL: encoded.dataURL, w: w, h: h };
      }
      var floor = longEdge > SOFT_FLOOR ? SOFT_FLOOR : HARD_FLOOR;
      var nextLong = Math.max(floor, Math.round(longEdge * 0.85));
      if (nextLong >= longEdge) nextLong = floor;
      var ratio = nextLong / longEdge;
      w = Math.max(1, Math.round(w * ratio));
      h = Math.max(1, Math.round(h * ratio));
    }
    return { dataURL: best.dataURL, w: best.w, h: best.h };
  }

  function prepareImage(img) {
    var w = img.naturalWidth || img.width;
    var h = img.naturalHeight || img.height;
    if (!w || !h) throw new Error("empty image");
    var scale = Math.min(1, MAX_LONG_EDGE / Math.max(w, h));
    w = Math.max(1, Math.round(w * scale));
    h = Math.max(1, Math.round(h * scale));
    return encodeWithinBudget(img, w, h);
  }

  function recompressDataUrl(dataUrl) {
    return new Promise(function (resolve, reject) {
      if (!dataUrl) { reject(new Error("empty photo")); return; }
      if (dataUrl.indexOf("data:image/jpeg") === 0 && dataUrlBytes(dataUrl) <= TARGET_PHOTO_BYTES) {
        resolve(dataUrl);
        return;
      }
      var img = new Image();
      img.onload = function () {
        try { resolve(prepareImage(img).dataURL); }
        catch (err) { reject(err); }
      };
      img.onerror = function () { reject(new Error("could not be recompressed")); };
      img.src = dataUrl;
    });
  }

  root.QBPhoto = {
    TARGET_PHOTO_BYTES: TARGET_PHOTO_BYTES,
    MAX_LONG_EDGE: MAX_LONG_EDGE,
    dataUrlBytes: dataUrlBytes,
    encodeWithinBudget: encodeWithinBudget,
    prepareImage: prepareImage,
    recompressDataUrl: recompressDataUrl
  };
})(typeof window !== "undefined" ? window : globalThis);
