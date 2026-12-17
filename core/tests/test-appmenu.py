#!/usr/bin/env python3
"""Checks the global app menu (#16): appmenu.py's label/shortcut/registrar/menu parsing and
Waybar slot JSON, plus appmenu-slot.sh's output when the daemon runs, is gone, or never ran.

No Hyprland or D-Bus needed:  core/tests/test-appmenu.py"""
import importlib.util
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest

here = os.path.dirname(os.path.abspath(__file__))
waybar = os.path.join(here, "..", "desktops", "shared", "waybar")
script = os.path.join(waybar, "appmenu.py")
slot_sh = os.path.join(waybar, "appmenu-slot.sh")

spec = importlib.util.spec_from_loader("appmenu", loader=None)
appmenu = importlib.util.module_from_spec(spec)
appmenu.__file__ = script
with open(script, encoding="utf-8") as handle:
    exec(compile(handle.read(), script, "exec"), appmenu.__dict__)  # noqa: S102


def top(label, children=None, kind="item"):
    return {"id": 0, "type": kind, "label": label, "children": children or []}


class Labels(unittest.TestCase):
    def test_mnemonics(self):
        self.assertEqual(appmenu.clean_label("_File"), "File")
        self.assertEqual(appmenu.clean_label("&Edit"), "Edit")
        self.assertEqual(appmenu.clean_label("Save _As…"), "Save As…")
        self.assertEqual(appmenu.clean_label("Fish && Chips"), "Fish & Chips")
        self.assertEqual(appmenu.clean_label("a__b"), "a_b")
        self.assertEqual(appmenu.clean_label("snake_ case & more"), "snake_ case & more")
        self.assertEqual(appmenu.clean_label(""), "")
        self.assertEqual(appmenu.clean_label(None), "")

    def test_shortcuts(self):
        self.assertEqual(appmenu.format_shortcut([["Control", "s"]]), "Ctrl+S")
        self.assertEqual(appmenu.format_shortcut([["Control", "Shift", "z"]]), "Ctrl+Shift+Z")
        self.assertEqual(appmenu.format_shortcut([]), "")
        self.assertEqual(appmenu.format_shortcut(None), "")

    def test_title_truncation(self):
        self.assertEqual(appmenu.truncate_title("Ghostty"), "Ghostty")
        long = "x" * 80
        out = appmenu.truncate_title(long)
        self.assertEqual(len(out), 60)
        self.assertTrue(out.endswith("…"))


class Registrar(unittest.TestCase):
    def test_register_get_unregister(self):
        store = appmenu.RegistrarStore()
        self.assertEqual(store.get_for_window(7), ("", "/"))
        store.register(7, ":1.42", "/MenuBar/1", pid=100)
        self.assertEqual(store.get_for_window(7), (":1.42", "/MenuBar/1"))
        self.assertEqual(store.get_all(), [(7, ":1.42", "/MenuBar/1")])
        self.assertTrue(store.unregister(7))
        self.assertFalse(store.unregister(7))
        self.assertEqual(store.get_all(), [])

    def test_match_by_pid(self):
        store = appmenu.RegistrarStore()
        store.register(1, ":1.10", "/a", pid=100)
        store.register(2, ":1.20", "/b", pid=200)
        self.assertEqual(store.match_active_window({"pid": 200, "class": "x"})["path"], "/b")
        self.assertEqual(store.match_active_window({"pid": 100})["service"], ":1.10")
        self.assertIsNone(store.match_active_window({"pid": 300}))
        self.assertIsNone(store.match_active_window({}))
        self.assertIsNone(appmenu.RegistrarStore().match_active_window({"pid": 100}))

    def test_match_uses_service_pids_and_latest_registration(self):
        store = appmenu.RegistrarStore()
        store.register(1, ":1.10", "/old")
        store.register(2, ":1.10", "/new")
        self.assertEqual(store.match_active_window({"pid": 55}, {":1.10": 55})["path"], "/new")

    def test_service_exit_drops_its_windows(self):
        store = appmenu.RegistrarStore()
        store.register(1, ":1.10", "/a", pid=1)
        store.register(2, ":1.10", "/b", pid=1)
        store.register(3, ":1.11", "/c", pid=2)
        self.assertEqual(sorted(store.unregister_service(":1.10")), [1, 2])
        self.assertEqual(store.get_all(), [(3, ":1.11", "/c")])


class DbusmenuParsing(unittest.TestCase):
    def test_layout(self):
        layout = (0, {}, [
            (1, {"label": "_File", "children-display": "submenu"}, [
                (10, {"label": "_New"}, []),
                (11, {"type": "separator"}, []),
                (12, {"type": "separator"}, []),
                (13, {"label": "_Save", "shortcut": [["Control", "s"]]}, []),
                (14, {"label": "Hidden", "visible": False}, []),
                (15, {"label": "Wrap", "toggle-type": "checkmark", "toggle-state": 1,
                      "enabled": False}, []),
                (16, {"type": "separator"}, []),
            ]),
            (2, {"label": "&Edit"}, []),
        ])
        root = appmenu.parse_dbusmenu_layout(layout)
        self.assertEqual([c["label"] for c in root["children"]], ["File", "Edit"])
        kids = root["children"][0]["children"]
        self.assertEqual([k["label"] or k["type"] for k in kids], ["New", "separator", "Save", "Wrap"])
        self.assertEqual(kids[2]["shortcut"], "Ctrl+S")
        self.assertFalse(kids[3]["enabled"])
        self.assertEqual(kids[3]["toggle_type"], "checkmark")
        self.assertEqual(kids[3]["toggle_state"], 1)
        self.assertTrue(root["children"][0]["has_submenu"])

    def test_bad_input(self):
        self.assertIsNone(appmenu.parse_dbusmenu_layout(None))
        self.assertIsNone(appmenu.parse_dbusmenu_layout((1, {})))


class GtkParsing(unittest.TestCase):
    def test_menubar_sections_and_submenus(self):
        groups = [
            (0, 0, [
                {"label": "_File", ":submenu": (0, 1)},
                {"label": "_View", ":submenu": (0, 2)},
            ]),
            (0, 1, [
                {"label": "_New", "action": "app.new"},
                {":section": (0, 3)},
            ]),
            (0, 3, [
                {"label": "_Quit", "action": "app.quit"},
            ]),
            (0, 2, [
                {"label": "Dark", "action": "app.theme", "target": "dark"},
                {"label": "Wrap", "action": "app.wrap"},
                {"label": "Locked", "action": "app.locked"},
            ]),
        ]
        states = {
            "theme": {"enabled": True, "state": "dark"},
            "wrap": {"enabled": True, "state": False},
            "locked": {"enabled": False, "state": None},
        }
        items = appmenu.parse_gtk_menus(groups, action_states=states)
        self.assertEqual([i["label"] for i in items], ["File", "View"])
        file_items = items[0]["children"]
        self.assertEqual([f["label"] or f["type"] for f in file_items], ["New", "separator", "Quit"])
        view = {v["label"]: v for v in items[1]["children"]}
        self.assertEqual((view["Dark"]["toggle_type"], view["Dark"]["toggle_state"]), ("radio", 1))
        self.assertEqual((view["Wrap"]["toggle_type"], view["Wrap"]["toggle_state"]), ("checkmark", 0))
        self.assertFalse(view["Locked"]["enabled"])

    def test_candidate_paths(self):
        paths = appmenu.gtk_candidate_paths("org.gnome.gedit", "org.gnome.gedit")
        self.assertIn("/org/gnome/gedit/menus/menubar", paths)
        self.assertEqual(appmenu.gtk_candidate_paths(":1.5", "ghostty"), [])


class WaybarOutput(unittest.TestCase):
    def test_menu_present_hides_title(self):
        items = [top("_File", [top("New")]), top("&Edit"), top("", kind="separator"), top("View")]
        slots, title, state = appmenu.build_slot_outputs(items, "doc.txt - Editor", "Editor")
        self.assertEqual(len(slots), 8)
        self.assertEqual([s["text"] for s in slots[:3]], ["File", "Edit", "View"])
        self.assertTrue(all(s["text"] == "" for s in slots[3:]))
        self.assertEqual(slots[0]["tooltip"], "Editor — File")
        self.assertEqual(title, {"text": "", "class": "empty"})
        self.assertEqual(len(state), 3)

    def test_no_menu_falls_back_to_title(self):
        for items in ([], None, [top("", kind="separator")]):
            slots, title, state = appmenu.build_slot_outputs(items, "Terminal  ~", "ghostty")
            self.assertTrue(all(s == {"text": "", "class": "empty"} for s in slots))
            self.assertEqual(title, {"text": "Terminal ~", "tooltip": "Terminal ~", "class": "active"})
            self.assertEqual(state, [])

    def test_no_menu_no_window(self):
        slots, title, _ = appmenu.build_slot_outputs([], "", "")
        self.assertEqual(title, {"text": "", "class": "empty"})
        self.assertTrue(all(s["text"] == "" for s in slots))

    def test_overflow(self):
        items = [top(f"M{i}") for i in range(10)]
        slots, title, state = appmenu.build_slot_outputs(items, "t", "app")
        self.assertEqual([s["text"] for s in slots], [f"M{i}" for i in range(7)] + ["»"])
        self.assertTrue(state[-1]["overflow"])
        self.assertEqual([i["label"] for i in state[-1]["items"]], ["M7", "M8", "M9"])
        self.assertEqual(title["text"], "")

    def test_exactly_eight(self):
        slots, _, state = appmenu.build_slot_outputs([top(f"M{i}") for i in range(8)])
        self.assertEqual(slots[7]["text"], "M7")
        self.assertFalse(any(s["overflow"] for s in state))

    def test_state_files_round_trip(self):
        tmp = tempfile.mkdtemp()
        try:
            slots, title, state = appmenu.build_slot_outputs([top("File")], "x", "y")
            appmenu.write_waybar_state(tmp, slots, title, {"slots": state})
            with open(os.path.join(tmp, "slot-0.json"), encoding="utf-8") as h:
                self.assertEqual(json.load(h)["text"], "File")
            env = dict(os.environ, XDG_RUNTIME_DIR=tmp)
            out = subprocess.run([sys.executable, script, "slot", "title"], env=env,
                                 capture_output=True, text=True, check=True).stdout
            self.assertEqual(json.loads(out)["text"], "")
        finally:
            shutil.rmtree(tmp)


class SlotScript(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.bin = os.path.join(self.tmp, "bin")
        os.makedirs(self.bin)
        self.state = os.path.join(self.tmp, "demiarch-appmenu")
        os.makedirs(self.state)
        self._stub("hyprctl", '#!/bin/sh\necho \'{"title":"Ghostty — ~/x","class":"ghostty","pid":5}\'\n')
        self.daemon = None

    def tearDown(self):
        if self.daemon:
            self.daemon.kill()
            self.daemon.wait()
        shutil.rmtree(self.tmp)

    def _stub(self, name, body):
        path = os.path.join(self.bin, name)
        with open(path, "w", encoding="utf-8") as h:
            h.write(body)
        os.chmod(path, 0o755)

    def run_slot(self, *args, hypr=True):
        env = dict(os.environ, XDG_RUNTIME_DIR=self.tmp, PATH=self.bin + ":" + os.environ["PATH"])
        if hypr:
            env["HYPRLAND_INSTANCE_SIGNATURE"] = "test"
        else:
            env.pop("HYPRLAND_INSTANCE_SIGNATURE", None)
        out = subprocess.run([slot_sh, *args], env=env, capture_output=True, text=True, check=True)
        self.assertEqual(out.stderr, "")
        return json.loads(out.stdout)

    def start_daemon(self):
        self.daemon = subprocess.Popen(["sleep", "60"])
        with open(os.path.join(self.state, "daemon.pid"), "w", encoding="utf-8") as h:
            h.write(f"{self.daemon.pid}\n")

    def test_no_daemon_title_falls_back_to_hyprctl(self):
        self.assertEqual(self.run_slot("title")["text"], "Ghostty — ~/x")
        self.assertEqual(self.run_slot("0"), {"text": "", "class": "empty"})

    def test_no_daemon_outside_hyprland(self):
        self.assertEqual(self.run_slot("title", hypr=False), {"text": "", "class": "empty"})

    def test_dead_daemon_is_ignored(self):
        self.start_daemon()
        self.daemon.kill()
        self.daemon.wait()
        with open(os.path.join(self.state, "slot-0.json"), "w", encoding="utf-8") as h:
            h.write('{"text":"Stale"}\n')
        self.assertEqual(self.run_slot("0"), {"text": "", "class": "empty"})
        self.assertEqual(self.run_slot("title")["text"], "Ghostty — ~/x")

    def test_running_daemon_menu_and_fallback(self):
        self.start_daemon()
        slots, title, state = appmenu.build_slot_outputs([top("File"), top("Edit")], "Doc", "ed")
        appmenu.write_waybar_state(self.state, slots, title, {"slots": state})
        self.assertEqual(self.run_slot("0")["text"], "File")
        self.assertEqual(self.run_slot("1")["text"], "Edit")
        self.assertEqual(self.run_slot("2")["text"], "")
        self.assertEqual(self.run_slot("title")["text"], "")
        slots, title, state = appmenu.build_slot_outputs([], "Doc", "ed")
        appmenu.write_waybar_state(self.state, slots, title, {"slots": state})
        self.assertEqual(self.run_slot("0")["text"], "")
        self.assertEqual(self.run_slot("title")["text"], "Doc")

    def test_unknown_slot(self):
        self.assertEqual(self.run_slot("9"), {"text": "", "class": "empty"})


if __name__ == "__main__":
    unittest.main(verbosity=1)
