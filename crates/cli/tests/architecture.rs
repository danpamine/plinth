//! Architecture test for the hexagonal workspace (ADR-001).
//!
//! The allowed edges live in `config/architecture/dependencies.toml`.
//! Every declared dependency on another workspace crate must appear in
//! the allowing crate's `allows` list, and each crate names its directory
//! in `path`. The check uses only the standard library, so enforcing it
//! adds no dependency to the workspace.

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

fn dependencies(manifest: &str) -> Vec<String> {
    let mut result = Vec::new();
    let mut in_dependencies = false;
    for line in manifest.lines() {
        let line = line.trim();
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        if line.starts_with('[') && line.ends_with(']') {
            let section = &line[1..line.len() - 1];
            in_dependencies = matches!(
                section,
                "dependencies" | "dev-dependencies" | "build-dependencies"
            );
            continue;
        }
        if in_dependencies && let Some((key, _)) = line.split_once('=') {
            let key = unquote(key);
            if key.is_empty() {
                continue;
            }
            result.push(key);
        }
    }
    result
}

fn check(root: &Path) -> Result<(), String> {
    let edges = allowed_edges(root);
    let mut violations = Vec::new();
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

#[test]
fn forbidden_dependency_is_rejected() {
    let root = workspace_root();
    let temp = TempDir::new("forbidden");
    let fixture = temp.path();
    fs::create_dir_all(fixture.join("config/architecture")).expect("create config directory");
    fs::copy(
        root.join("config/architecture/dependencies.toml"),
        fixture.join("config/architecture/dependencies.toml"),
    )
    .expect("copy dependency table");
    for path in ["crates/domain", "crates/app", "crates/cli"] {
        fs::create_dir_all(fixture.join(path)).expect("create crate directory");
        fs::copy(
            root.join(path).join("Cargo.toml"),
            fixture.join(path).join("Cargo.toml"),
        )
        .expect("copy manifest");
    }

    let domain = fixture.join("crates/domain/Cargo.toml");
    let mut manifest = fs::read_to_string(&domain).expect("read domain manifest");
    manifest.push_str("\n[dependencies]\nplinth-app = { path = \"../app\" }\n");
    fs::write(&domain, manifest).expect("write forbidden dependency");

    let error = check(fixture).expect_err("forbidden edge must be rejected");
    println!("rejected: {error}");
    assert!(error.contains("plinth-domain -> plinth-app"), "{error}");
}
