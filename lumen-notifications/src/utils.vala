public class Utils {
    public static string THEME_FILE {
        owned get {
            return LumenCommon.Paths.theme_file(
                "LUMEN_NOTIFICATIONS_THEME_FILE", "notifications.json",
                null);
        }
    }

    // Apps send full HTML, unclosed tags and bare '&' that Pango rejects; keep
    // only tags Pango understands and escape the rest so the result always parses.
    public static string body_to_markup(string body) {
        var sb = new StringBuilder();
        // Open tags, so dangling ones get closed and stray closes ignored.
        var open = new GLib.Queue<string>();
        int len = body.length; // byte length
        int i = 0;
        // Byte-wise scan is UTF-8 safe: multi-byte sequences never contain
        // '<', '>' or '&'.
        while (i < len) {
            char c = body[i];
            if (c == '<' && !(body[i + 1].isalpha() || body[i + 1] == '/')) {
                // "< 5 >", "a<b": can't open a tag, so it's text.
                sb.append("&lt;");
                i++;
            } else if (c == '<') {
                int close = body.index_of_char('>', i + 1);
                if (close < 0) {
                    // No closing '>' — treat the rest as literal text.
                    sb.append(Markup.escape_text(body.substring(i)));
                    break;
                }
                string tag = body.substring(i, close - i + 1);
                emit_tag(sb, open, tag);
                i = close + 1;
            } else if (c == '&') {
                // Preserve valid entities, escape bare ampersands.
                if (is_entity(body, i)) {
                    sb.append_c('&');
                } else {
                    sb.append("&amp;");
                }
                i++;
            } else {
                sb.append_c(c);
                i++;
            }
        }
        // Close anything still open, innermost first.
        while (!open.is_empty()) {
            sb.append("</%s>".printf(open.pop_head()));
        }
        return sb.str;
    }

    private static void emit_tag(StringBuilder sb, GLib.Queue<string> open, string tag) {
        string inner = tag.substring(1, tag.length - 2).strip(); // strip <>
        bool closing = inner.has_prefix("/");
        if (closing) inner = inner.substring(1).strip();

        // Tag name is up to the first whitespace or '/'.
        string name = inner;
        int sp = -1;
        for (int k = 0; k < inner.length; k++) {
            char ch = inner[k];
            if (ch == ' ' || ch == '\t' || ch == '\n' || ch == '/') { sp = k; break; }
        }
        if (sp >= 0) name = inner.substring(0, sp);
        name = name.down();

        switch (name) {
            case "b":
            case "i":
            case "u":
                if (closing) {
                    // Only emit a close if it matches the innermost open tag;
                    // otherwise drop it to keep nesting valid.
                    if (!open.is_empty() && open.peek_head() == name) {
                        sb.append("</%s>".printf(name));
                        open.pop_head();
                    }
                } else {
                    sb.append("<%s>".printf(name));
                    open.push_head(name);
                }
                return;
            case "a":
                // GtkLabel links aren't actionable in a transient banner; keep
                // the link's visible text and drop the tag itself.
                return;
            case "br":
                sb.append_c('\n');
                return;
            case "img":
                // Pango has no <img>; surface the alt text if present.
                string? alt = attr_value(inner, "alt");
                if (alt != null) sb.append(Markup.escape_text(alt));
                return;
            default:
                return; // unknown tag: drop it
        }
    }

    // Extract attribute value (handles single or double quotes).
    private static string? attr_value(string inner, string attr) {
        int idx = inner.down().index_of(attr + "=");
        if (idx < 0) return null;
        int v = idx + attr.length + 1;
        if (v >= inner.length) return null;
        char q = inner[v];
        if (q == '"' || q == '\'') {
            int end = inner.index_of_char(q, v + 1);
            if (end < 0) return null;
            return inner.substring(v + 1, end - (v + 1));
        }
        // Unquoted: read until whitespace or '>'.
        int end = v;
        while (end < inner.length) {
            char ch = inner[end];
            if (ch == ' ' || ch == '\t' || ch == '>') break;
            end++;
        }
        return inner.substring(v, end - v);
    }

    // Does the '&' at byte position `pos` begin a valid XML entity?
    private static bool is_entity(string s, long pos) {
        int semi = s.index_of_char(';', (int) pos + 1);
        if (semi < 0 || semi - pos > 12) return false;
        string ent = s.substring(pos + 1, semi - pos - 1);
        if (ent == "amp" || ent == "lt" || ent == "gt"
            || ent == "quot" || ent == "apos") return true;
        // Numeric: &#123; or &#x1F;
        if (ent.has_prefix("#")) {
            string num = ent.substring(1);
            if (num.has_prefix("x") || num.has_prefix("X")) num = num.substring(1);
            if (num.length == 0) return false;
            for (int k = 0; k < num.length; k++) {
                if (!num[k].isxdigit()) return false;
            }
            return true;
        }
        return false;
    }
}
