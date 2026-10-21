#!/usr/bin/env python3
"""Make xodus keep the decrypted image's name on macOS (patches/xodus-cli/0001), editing
crates/xodus-cli/src/commands/run.rs whatever its surrounding text looks like."""
import re
import sys

path = sys.argv[1]
src = open(path).read()
if "xodus-image-" in src:
    print("already applied"); sys.exit(0)

# the non-Linux make_temp_file, with or without Ferestre's extra `name` parameter
m = re.search(r'#\[cfg\(not\(target_os = "linux"\)\)\]\nfn make_temp_file\((?P<args>[^)]*)\) -> std::io::Result<std::fs::File> \{\n'
              r'    if folder\.is_empty\(\) \{\n        tempfile\(\)\n    \} else \{\n        tempfile_in\(folder\)\n    \}\n\}\n', src)
if not m:
    print("non-Linux make_temp_file not found; nothing changed"); sys.exit(1)
args = m.group("args")
new = f'''/// macOS: keep the decrypted image's name on the private RAM disk (detached at exit) so Wine
/// can reopen it and give every handle its own file position (no /proc on macOS).
#[cfg(target_os = "macos")]
fn make_temp_file({args}) -> std::io::Result<std::fs::File> {{
    if folder.is_empty() {{
        return tempfile::tempfile();
    }}
    let (file, _path) = tempfile::Builder::new()
        .prefix("xodus-image-")
        .tempfile_in(folder)?
        .keep()
        .map_err(|e| e.error)?;
    Ok(file)
}}

#[cfg(not(any(target_os = "linux", target_os = "macos")))]
fn make_temp_file({args}) -> std::io::Result<std::fs::File> {{
    if folder.is_empty() {{
        tempfile()
    }} else {{
        tempfile_in(folder)
    }}
}}
'''
src = src[:m.start()] + new + src[m.end():]
# tempfile/tempfile_in are now only used off macOS; keep tempdir for macOS's prepare()
src = src.replace('#[cfg(not(target_os = "linux"))]\nuse tempfile::{tempdir, tempfile, tempfile_in};',
                  '#[cfg(target_os = "macos")]\nuse tempfile::tempdir;\n'
                  '#[cfg(not(any(target_os = "linux", target_os = "macos")))]\nuse tempfile::{tempfile, tempfile_in};')
open(path, "w").write(src)
print("run.rs updated")
