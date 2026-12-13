using LumenCommon;
namespace LumenSettings {

    public class JsonStore : GLib.Object {
        public string path { get; construct; }
        GLib.HashTable<string, Json.Node> values =
            new GLib.HashTable<string, Json.Node>(str_hash, str_equal);
        GLib.GenericSet<string> dirty = new GLib.GenericSet<string>(str_hash, str_equal);

        public JsonStore(string path) {
            GLib.Object(path: path);
            load();
        }

        public string? get_string(string key) {
            var n = values.lookup(key);
            if (n == null || n.get_value_type() != typeof(string)) return null;
            return n.get_string();
        }

        public int64 get_int(string key, int64 fallback) {
            var n = values.lookup(key);
            if (n == null || n.get_value_type() != typeof(int64)) return fallback;
            return n.get_int();
        }

        public void set_string(string key, string val) {
            var n = new Json.Node(Json.NodeType.VALUE);
            n.set_string(val);
            put(key, n);
        }

        public void set_int(string key, int64 val) {
            var n = new Json.Node(Json.NodeType.VALUE);
            n.set_int(val);
            put(key, n);
        }

        public bool get_bool(string key, bool fallback) {
            var n = values.lookup(key);
            if (n == null || n.get_value_type() != typeof(bool)) return fallback;
            return n.get_boolean();
        }

        public void set_bool(string key, bool val) {
            var n = new Json.Node(Json.NodeType.VALUE);
            n.set_boolean(val);
            put(key, n);
        }

        // Missing/non-array keys read as empty; non-string elements are dropped.
        public string[] get_string_array(string key) {
            string[] result = {};
            var n = values.lookup(key);
            if (n == null || n.get_node_type() != Json.NodeType.ARRAY) return result;
            foreach (var elem in n.get_array().get_elements()) {
                if (elem.get_node_type() != Json.NodeType.VALUE) continue;
                if (elem.get_value_type() != typeof(string)) continue;
                result += elem.get_string();
            }
            return result;
        }

        public void set_string_array(string key, string[] vals) {
            var arr = new Json.Array();
            foreach (var v in vals) arr.add_string_element(v);
            var n = new Json.Node(Json.NodeType.ARRAY);
            n.set_array(arr);
            put(key, n);
        }

        void put(string key, Json.Node n) {
            values.insert(key, n);
            dirty.add(key);
        }

        // Several pages hold a store of the same file (theme.json: Panel, Wallpaper);
        // merge onto the file as it is now so one page's stale snapshot can't undo another's keys.
        public void save() {
            new LumenCommon.ThemeJson(path).root().foreach_member((obj, name, node) => {
                if (!dirty.contains(name)) values.insert(name, node.copy());
            });
            Paths.ensure_dir();
            var obj = new Json.Object();
            values.foreach((k, v) => { obj.set_member(k, v); });
            var root = new Json.Node(Json.NodeType.OBJECT);
            root.set_object(obj);
            var gen = new Json.Generator();
            gen.root = root;
            gen.pretty = true;
            try {
                gen.to_file(path);
                dirty.remove_all();   // later saves take these keys from the file again
            } catch (Error e) {
                stderr.printf("lumen-settings: JsonStore.save(%s): %s\n", path, e.message);
            }
        }

        void load() {
            new LumenCommon.ThemeJson(path).root().foreach_member((obj, name, node) => {
                values.insert(name, node.copy());
            });
        }
    }
}
