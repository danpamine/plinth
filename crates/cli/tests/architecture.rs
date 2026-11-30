//! Architecture test for the hexagonal workspace (ADR-001).
//!
//! The allowed edges live in `config/architecture/dependencies.toml`.
//! Every declared dependency on another workspace crate must appear in
//! the allowing crate's `allows` list, and each crate names its directory
//! in `path`. Every crate directory under `crates/` must appear in the
//! table, and a dependency declared as a subtable or in a target section
//! counts like one in a plain table. The check uses only the standard
//! library, so enforcing it adds no dependency to the workspace.

use std::collections::HashMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicUsize, Ordering};

static NEXT_TEMP: AtomicUsize = AtomicUsize::new(0);

struct TempDir(PathBuf);

impl TempDir {
    fn new(label: &str) -> Self {
        let mut path = std::env::temp_dir();
        path.push(format!(
            "plinth-architecture-{label}-{}-{}",
            std::process::id(),
            NEXT_TEMP.fetch_add(1, Ordering::Relaxed)
        ));
        fs::create_dir(&path).expect("create temporary directory");
        Self(path)
    }

    fn path(&self) -> &Path {
        &self.0
    }
}

impl Drop for TempDir {
    fn drop(&mut self) {
        fs::remove_dir_all(&self.0).expect("remove temporary directory");
    }
}

fn workspace_root() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR"))
        .ancestors()
        .nth(2)
        .expect("crate directory is two levels below the workspace root")
        .to_path_buf()
}

fn unquote(value: &str) -> String {
    value.trim().trim_matches('"').to_string()
}

struct Crate {
    path: String,
    allows: Vec<String>,
}

fn allowed_edges(root: &Path) -> HashMap<String, Crate> {
    let path = root.join("config/architecture/dependencies.toml");
    let text = fs::read_to_string(&path)
        .unwrap_or_else(|error| panic!("cannot read {}: {error}", path.display()));
    let mut edges = HashMap::new();
    let mut current = String::new();
    let mut current_path = String::new();
    for line in text.lines() {
        let line = line.trim();
        if let Some(value) = line.strip_prefix("name =") {
            current = unquote(value);
            current_path = String::new();
        } else if let Some(value) = line.strip_prefix("path =") {
            current_path = unquote(value);
        } else if let Some(value) = line.strip_prefix("allows =") {
            assert!(!current.is_empty(), "allows without a crate name");
            let list = value.trim().trim_start_matches('[').trim_end_matches(']');
            let allowed = list
                .split(',')
                .map(unquote)
                .filter(|name| !name.is_empty())
                .collect();
            let path = current_path.clone();
            assert!(!path.is_empty(), "crate {current} has no path");
            edges.insert(
                current.clone(),
                Crate {
                    path,
                    allows: allowed,
                },
            );
        }
    }
    edges
}

const DEPENDENCY_SECTIONS: [&str; 3] = ["dependencies", "dev-dependencies", "build-dependencies"];

/// Classifies a manifest section: `Some("")` is a plain dependency table,
/// `Some(name)` is a subtable that declares one dependency, and `None` is
/// not a dependency section. A target section such as
/// `[target.'cfg(unix)'.dependencies]` is a plain table and
/// `[dependencies.foo]` declares `foo`.
fn dependency_section(section: &str) -> Option<&str> {
    let mut parts = section.rsplit('.');
    let last = parts.next()?;
    if DEPENDENCY_SECTIONS.contains(&last) {
        return Some("");
    }
    if parts
        .next()
        .is_some_and(|part| DEPENDENCY_SECTIONS.contains(&part))
    {
        return Some(last);
    }
    None
}

/// Reads a `package = "name"` field from an inline dependency table.
fn inline_package(value: &str) -> Option<String> {
    value
        .trim()
        .trim_start_matches('{')
        .trim_end_matches('}')
        .split(',')
        .find_map(|field| {
            let (key, value) = field.split_once('=')?;
            (unquote(key) == "package").then(|| unquote(value))
        })
}

fn dependencies(manifest: &str) -> Vec<String> {
    let mut result = Vec::new();
    let mut plain = false;
    let mut subtable = None;
    for line in manifest.lines() {
        let line = line.trim();
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        if line.starts_with('[') && line.ends_with(']') {
            let section = &line[1..line.len() - 1];
            plain = false;
            subtable = None;
            if let Some(name) = dependency_section(section) {
                if name.is_empty() {
                    plain = true;
                } else {
                    result.push(name.to_string());
                    subtable = Some(result.len() - 1);
                }
            }
            continue;
        }
        if let Some((key, value)) = line.split_once('=') {
            if plain {
                let key = unquote(key);
                if let Some((name, field)) = key.split_once('.') {
                    // A dotted key belongs to one dependency: the first
                    // segment names it, and `package` overrides the name.
                    if field == "package" {
                        result.push(unquote(value));
                    } else {
                        result.push(name.to_string());
                    }
                } else {
                    result.push(inline_package(value).unwrap_or(key));
                }
            } else if let Some(index) = subtable
                && unquote(key) == "package"
            {
                result[index] = unquote(value);
            }
        }
    }
    result
}

/// Every crate directory under `crates/` must have a table entry, so a
/// crate added to the workspace cannot escape the direction check.
fn crate_directories(root: &Path) -> Vec<String> {
    let crates = root.join("crates");
    let entries = fs::read_dir(&crates)
        .unwrap_or_else(|error| panic!("cannot read {}: {error}", crates.display()));
    let mut directories = Vec::new();
    for entry in entries {
        let entry = entry.expect("read crates directory entry");
        let path = entry.path();
        if path.join("Cargo.toml").is_file() {
            directories.push(format!("crates/{}", entry.file_name().to_string_lossy()));
        }
    }
    directories.sort();
    directories
}

fn check(root: &Path) -> Result<(), String> {
    let edges = allowed_edges(root);
    let mut violations = Vec::new();
    for directory in crate_directories(root) {
        if !edges.values().any(|entry| entry.path == directory) {
            violations.push(format!("{directory} is not in dependencies.toml"));
        }
    }
    for (crate_name, entry) in &edges {
        let manifest_path = root.join(&entry.path).join("Cargo.toml");
        let manifest = fs::read_to_string(&manifest_path)
            .unwrap_or_else(|error| panic!("cannot read {}: {error}", manifest_path.display()));
        for dependency in dependencies(&manifest) {
            if edges.contains_key(&dependency) && !entry.allows.contains(&dependency) {
                violations.push(format!("{crate_name} -> {dependency}"));
            }
        }
    }
    if violations.is_empty() {
        Ok(())
    } else {
        Err(format!(
            "forbidden workspace dependencies: {}",
            violations.join(", ")
        ))
    }
}

#[test]
fn intact_workspace_has_only_allowed_edges() {
    assert_eq!(check(&workspace_root()), Ok(()));
}

fn fixture(label: &str) -> TempDir {
    let root = workspace_root();
    let temp = TempDir::new(label);
    let path = temp.path();
    fs::create_dir_all(path.join("config/architecture")).expect("create config directory");
    fs::copy(
        root.join("config/architecture/dependencies.toml"),
        path.join("config/architecture/dependencies.toml"),
    )
    .expect("copy dependency table");
    for crate_path in ["crates/domain", "crates/app", "crates/cli"] {
        fs::create_dir_all(path.join(crate_path)).expect("create crate directory");
        fs::copy(
            root.join(crate_path).join("Cargo.toml"),
            path.join(crate_path).join("Cargo.toml"),
        )
        .expect("copy manifest");
    }
    temp
}

fn append_manifest(root: &Path, crate_path: &str, text: &str) {
    let manifest = root.join(crate_path).join("Cargo.toml");
    let mut content = fs::read_to_string(&manifest).expect("read manifest");
    content.push_str(text);
    fs::write(&manifest, content).expect("write manifest");
}

fn forbidden_edge_error(root: &Path) -> String {
    let error = check(root).expect_err("forbidden edge must be rejected");
    println!("rejected: {error}");
    error
}

#[test]
fn forbidden_edge_in_a_plain_table_is_rejected() {
    let temp = fixture("plain");
    append_manifest(
        temp.path(),
        "crates/domain",
        "\n[dependencies]\nplinth-app = { path = \"../app\" }\n",
    );
    let error = forbidden_edge_error(temp.path());
    assert!(error.contains("plinth-domain -> plinth-app"), "{error}");
}

#[test]
fn forbidden_edge_in_a_subtable_is_rejected() {
    let temp = fixture("subtable");
    append_manifest(
        temp.path(),
        "crates/domain",
        "\n[dependencies.plinth-app]\npackage = \"plinth-app\"\npath = \"../app\"\n",
    );
    append_manifest(
        temp.path(),
        "crates/domain",
        "\n[dependencies.ignored.nested]\n",
    );
    let error = forbidden_edge_error(temp.path());
    assert!(error.contains("plinth-domain -> plinth-app"), "{error}");
}

#[test]
fn forbidden_edge_in_a_target_section_is_rejected() {
    let temp = fixture("target");
    append_manifest(
        temp.path(),
        "crates/domain",
        "\n[target.'cfg(unix)'.dependencies]\n\
         plinth-app = { path = \"../app\" }\n",
    );
    let error = forbidden_edge_error(temp.path());
    assert!(error.contains("plinth-domain -> plinth-app"), "{error}");
}

#[test]
fn forbidden_edge_with_a_renamed_dependency_is_rejected() {
    let temp = fixture("renamed");
    append_manifest(
        temp.path(),
        "crates/domain",
        "\n[dependencies]\n\
         app = { path = \"../app\", package = \"plinth-app\" }\n",
    );
    let error = forbidden_edge_error(temp.path());
    assert!(error.contains("plinth-domain -> plinth-app"), "{error}");
}

#[test]
fn forbidden_edge_with_a_dotted_workspace_key_is_rejected() {
    let temp = fixture("dotted-workspace");
    append_manifest(
        temp.path(),
        "crates/domain",
        "\n[dependencies]\nplinth-app.workspace = true\n",
    );
    let error = forbidden_edge_error(temp.path());
    assert!(error.contains("plinth-domain -> plinth-app"), "{error}");
}

#[test]
fn forbidden_edge_with_a_dotted_path_key_is_rejected() {
    let temp = fixture("dotted-path");
    append_manifest(
        temp.path(),
        "crates/domain",
        "\n[dependencies]\nplinth-app.path = \"../app\"\n",
    );
    let error = forbidden_edge_error(temp.path());
    assert!(error.contains("plinth-domain -> plinth-app"), "{error}");
}

#[test]
fn forbidden_edge_with_a_dotted_package_key_is_rejected() {
    let temp = fixture("dotted-package");
    append_manifest(
        temp.path(),
        "crates/domain",
        "\n[dependencies]\napp.package = \"plinth-app\"\n",
    );
    let error = forbidden_edge_error(temp.path());
    assert!(error.contains("plinth-domain -> plinth-app"), "{error}");
}

#[test]
fn crate_without_a_table_entry_is_rejected() {
    let temp = fixture("member");
    let rogue = temp.path().join("crates/rogue");
    fs::create_dir_all(&rogue).expect("create rogue crate directory");
    fs::write(
        rogue.join("Cargo.toml"),
        "[package]\nname = \"plinth-rogue\"\n",
    )
    .expect("write rogue manifest");
    let error = check(temp.path()).expect_err("unlisted crate must be rejected");
    assert!(
        error.contains("crates/rogue is not in dependencies.toml"),
        "{error}"
    );
}
