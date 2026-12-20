// Presentation-only matching. Offsets refer to the untouched UTF-16 source.
// Tags select a palette, never supply a title or change source text.
(function (root) {
  function matchTitle(source) {
    var lines = [], re = /[^\n]*(?:\n|$)/g, m, code = '', answer = false;
    while ((m = re.exec(source)) && m[0]) {
      var raw = m[0], text = raw.replace(/\r?\n$/, ''), t = text.trim();
      var fence = /^\s*(`{3,}|~{3,})/.exec(text);
      if (fence) {
        if (!code) code = fence[1][0];
        else if (code === fence[1][0]) code = '';
        continue;
      }
      if (code) continue;
      if (/^\s*:::\s*answer\b/i.test(text)) { answer = true; continue; }
      if (answer) { if (t === ':::') answer = false; continue; }
      if (t) lines.push({start:m.index, end:m.index + text.length, text:text});
    }
    for (var i = 0; i < lines.length; i++) {
      var h = /^ {0,3}#{1,6}[ \t]+(.+?)\s*#*\s*$/.exec(lines[i].text);
      if (h && h[1].trim()) return lines[i];
      if (i + 1 < lines.length && /^\r?\n$/.test(source.slice(lines[i].end, lines[i+1].start))
          && /^ {0,3}(?:=+|-+)\s*$/.test(lines[i+1].text)
          && !/^[>#|`~*+\-]/.test(lines[i].text.trim())) {
        return {start:lines[i].start,end:lines[i+1].end,text:lines[i].text};
      }
    }
    if (!lines.length) return null;
    // A fallback must really be the first visible line, not text found after
    // code/hidden answers. Reject prose, media, lists, links and long headings.
    var first = lines[0], t = first.text.trim();
    if (source.slice(0, first.start).trim() || Array.from(t).length > 48
        || /^[>#|`~*+\-\[!:@]/.test(t) || /^\d+[.)、]/.test(t)
        || /[。！？!?；;]$/.test(t) || !lines[1]) return null;
    if (/^[A-Za-z][A-Za-z '\u2019.\-]{0,39}$/.test(t)) return first;
    if (Array.from(t).length <= 28 && !/[，,。！？!?；;：:]$/.test(t)) return first;
    return null;
  }
  function theme(tag) {
    if (/法律|法规|法典/.test(tag)) return 'law';
    if (/英语|词汇|四级|六级|考研/.test(tag)) return 'vocabulary';
    return 'general';
  }
  var api = {matchTitle:matchTitle,theme:theme};
  root.ContentLayout = api;
  if (typeof module !== 'undefined') module.exports = api;
})(typeof window !== 'undefined' ? window : globalThis);
