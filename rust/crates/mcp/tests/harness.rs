//! Harnais d'intégration : lance le binaire `auto-sheet-mcp`, dialogue en
//! JSON-RPC sur stdin/stdout et vérifie les réponses, comme un client MCP.
//!
//! Chaque test travaille dans un dossier temporaire qui sert de
//! `AUTO_SHEET_WORKSPACE`, avec une copie de `rust/fixtures/expected_tablature.json`.

use std::io::{BufRead, BufReader, Write};
use std::path::{Path, PathBuf};
use std::process::{Child, ChildStdin, ChildStdout, Command, Stdio};

use serde_json::{json, Value};

/// Client MCP minimal sur le binaire.
struct Serveur {
    child: Child,
    stdin: ChildStdin,
    stdout: BufReader<ChildStdout>,
    next_id: i64,
}

impl Serveur {
    fn new(workspace: &Path, env: &[(&str, &str)]) -> Self {
        let mut command = Command::new(env!("CARGO_BIN_EXE_auto-sheet-mcp"));
        command
            .env("AUTO_SHEET_WORKSPACE", workspace)
            .env_remove("AUTO_SHEET_CLI")
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::null());
        for (key, value) in env {
            command.env(key, value);
        }
        let mut child = command.spawn().expect("lancement du serveur MCP");
        let stdin = child.stdin.take().expect("stdin du serveur");
        let stdout = BufReader::new(child.stdout.take().expect("stdout du serveur"));
        Self {
            child,
            stdin,
            stdout,
            next_id: 0,
        }
    }

    fn send_line(&mut self, line: &str) {
        writeln!(self.stdin, "{line}").expect("écriture dans stdin");
        self.stdin.flush().expect("flush de stdin");
    }

    fn read(&mut self) -> Value {
        let mut line = String::new();
        let read = self.stdout.read_line(&mut line).expect("lecture de stdout");
        assert!(read > 0, "le serveur a fermé stdout sans répondre");
        serde_json::from_str(&line).unwrap_or_else(|error| {
            panic!("réponse illisible ({error}) : {line}");
        })
    }

    fn request(&mut self, method: &str, params: Value) -> Value {
        self.next_id += 1;
        let id = self.next_id;
        self.send_line(
            &json!({"jsonrpc": "2.0", "id": id, "method": method, "params": params}).to_string(),
        );
        let response = self.read();
        assert_eq!(response["jsonrpc"], "2.0", "{response}");
        assert_eq!(response["id"], json!(id), "{response}");
        response
    }

    fn initialize(&mut self) -> Value {
        let response = self.request(
            "initialize",
            json!({
                "protocolVersion": "2025-06-18",
                "capabilities": {},
                "clientInfo": {"name": "harnais", "version": "0"}
            }),
        );
        assert!(response.get("error").is_none(), "{response}");
        self.send_line(
            &json!({"jsonrpc": "2.0", "method": "notifications/initialized"}).to_string(),
        );
        response["result"].clone()
    }

    /// Appelle un outil et renvoie le résultat brut (content + isError).
    fn tool(&mut self, name: &str, arguments: Value) -> Value {
        let response = self.request("tools/call", json!({"name": name, "arguments": arguments}));
        assert!(
            response.get("error").is_none(),
            "erreur JSON-RPC inattendue : {response}"
        );
        response["result"].clone()
    }
}

impl Drop for Serveur {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

/// Contenu JSON d'un résultat d'outil réussi.
fn contenu(result: &Value) -> Value {
    assert_eq!(
        result["isError"],
        json!(false),
        "outil en erreur : {result}"
    );
    let text = result["content"][0]["text"]
        .as_str()
        .unwrap_or_else(|| panic!("content text manquant : {result}"));
    serde_json::from_str(text).unwrap_or_else(|error| panic!("JSON illisible ({error}) : {text}"))
}

/// Message d'erreur d'un résultat d'outil en échec.
fn erreur(result: &Value) -> String {
    assert_eq!(
        result["isError"],
        json!(true),
        "succès inattendu : {result}"
    );
    result["content"][0]["text"]
        .as_str()
        .unwrap_or_default()
        .to_string()
}

/// Dossier temporaire, supprimé à la fin du test.
struct Bac(PathBuf);

impl Bac {
    fn new(tag: &str) -> Self {
        use std::sync::atomic::{AtomicUsize, Ordering};
        static COUNTER: AtomicUsize = AtomicUsize::new(0);
        let id = COUNTER.fetch_add(1, Ordering::Relaxed);
        let path =
            std::env::temp_dir().join(format!("auto-sheet-mcp-{tag}-{}-{id}", std::process::id()));
        let _ = std::fs::remove_dir_all(&path);
        std::fs::create_dir_all(&path).expect("dossier temporaire");
        Self(path)
    }

    fn path(&self) -> &Path {
        &self.0
    }

    /// Copie la fixture d'or en `tablature.json`.
    fn fixture(&self) -> PathBuf {
        let source =
            Path::new(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/expected_tablature.json");
        let destination = self.0.join("tablature.json");
        std::fs::copy(&source, &destination).expect("copie de la fixture");
        destination
    }
}

impl Drop for Bac {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

#[test]
fn initialize_puis_liste_des_outils() {
    let bac = Bac::new("init");
    let mut serveur = Serveur::new(bac.path(), &[]);
    let initialized = serveur.initialize();
    assert_eq!(initialized["protocolVersion"], "2025-06-18");
    assert_eq!(initialized["serverInfo"]["name"], "auto-sheet-mcp");
    assert_eq!(
        initialized["capabilities"]["tools"]["listChanged"],
        json!(false)
    );

    let listed = serveur.request("tools/list", json!({}));
    let tools = listed["result"]["tools"].as_array().expect("tableau tools");
    assert_eq!(tools.len(), 11, "{listed}");
    let mut names: Vec<&str> = tools
        .iter()
        .map(|tool| tool["name"].as_str().expect("nom d'outil"))
        .collect();
    names.sort_unstable();
    let expected = [
        "chapters_list",
        "export",
        "generate",
        "render_tab",
        "rerender",
        "review",
        "tablature_move_note",
        "tablature_read",
        "tablature_remove_note",
        "tablature_set_note",
        "tablature_stats",
    ];
    assert_eq!(names, expected);
    for tool in tools {
        assert!(
            tool["inputSchema"]["type"] == json!("object"),
            "schéma manquant : {tool}"
        );
        assert!(
            tool["description"]
                .as_str()
                .is_some_and(|text| !text.is_empty()),
            "description manquante : {tool}"
        );
    }
}

#[test]
fn lit_filtre_et_statistique_la_fixture() {
    let bac = Bac::new("lecture");
    bac.fixture();
    let mut serveur = Serveur::new(bac.path(), &[]);
    serveur.initialize();

    let tout = contenu(&serveur.tool("tablature_read", json!({"dir": "."})));
    assert_eq!(tout["noteCount"], 6, "{tout}");
    assert_eq!(tout["count"], 6);
    assert_eq!(tout["tuning"], json!([40, 45, 50, 55, 59, 64]));

    let partiel = contenu(&serveur.tool(
        "tablature_read",
        json!({"dir": ".", "cell_start": 8, "cell_end": 16}),
    ));
    assert_eq!(partiel["count"], 3, "{partiel}");
    assert_eq!(partiel["notes"][0]["cell"], 8);

    let corde = contenu(&serveur.tool("tablature_read", json!({"dir": ".", "string": 5})));
    assert_eq!(corde["count"], 1, "{corde}");
    assert_eq!(corde["notes"][0]["cell"], 20);

    let stats = contenu(&serveur.tool("tablature_stats", json!({"dir": "."})));
    assert_eq!(stats["noteCount"], 6);
    assert_eq!(stats["medianFret"], json!(0.0));
    assert_eq!(stats["maxFret"], 0);
    assert_eq!(stats["notesAbove12"], 0);
    assert_eq!(stats["handMovement"]["total"], 0);
    assert_eq!(stats["stringsUsed"], 6);
    assert!(
        stats["densityPer10s"].as_f64().expect("densité") > 0.0,
        "{stats}"
    );

    let revue = contenu(&serveur.tool("review", json!({"dir": "."})));
    assert_eq!(revue["issueCount"], 0, "{revue}");
}

#[test]
fn edite_ajoute_deplace_et_supprime() {
    let bac = Bac::new("edition");
    let fichier = bac.fixture();
    let mut serveur = Serveur::new(bac.path(), &[]);
    serveur.initialize();

    let ajout = contenu(&serveur.tool(
        "tablature_set_note",
        json!({"dir": ".", "cell": 2, "string": 3, "fret": 7}),
    ));
    assert_eq!(ajout["action"], "added", "{ajout}");
    assert_eq!(ajout["noteCount"], 7);

    // Le fichier est bien écrit sur disque.
    let disque: Value = serde_json::from_slice(&std::fs::read(&fichier).expect("relecture"))
        .expect("JSON sur disque");
    assert_eq!(disque["notes"].as_array().expect("notes").len(), 7);

    let remplacement = contenu(&serveur.tool(
        "tablature_set_note",
        json!({"dir": ".", "cell": 2, "string": 3, "fret": 9, "harmonic": true}),
    ));
    assert_eq!(remplacement["action"], "replaced", "{remplacement}");
    assert_eq!(remplacement["note"]["fret"], 9);
    assert_eq!(remplacement["note"]["harmonic"], json!(true));
    assert_eq!(remplacement["noteCount"], 7);

    let deplacement = contenu(&serveur.tool(
        "tablature_move_note",
        json!({"dir": ".", "from_cell": 2, "from_string": 3, "to_cell": 3, "to_string": 4}),
    ));
    assert_eq!(deplacement["to"]["cell"], 3);
    assert_eq!(deplacement["note"]["fret"], 9);
    assert_eq!(deplacement["noteCount"], 7);

    let verif = contenu(&serveur.tool(
        "tablature_read",
        json!({"dir": ".", "cell_start": 2, "cell_end": 3, "string": 4}),
    ));
    assert_eq!(verif["count"], 1, "{verif}");
    assert_eq!(verif["notes"][0]["cell"], 3);

    let suppression = contenu(&serveur.tool(
        "tablature_remove_note",
        json!({"dir": ".", "cell": 3, "string": 4}),
    ));
    assert_eq!(suppression["removed"], json!(true));
    assert_eq!(suppression["noteCount"], 6);

    let deja_vide = contenu(&serveur.tool(
        "tablature_remove_note",
        json!({"dir": ".", "cell": 3, "string": 4}),
    ));
    assert_eq!(deja_vide["removed"], json!(false));
    assert_eq!(deja_vide["noteCount"], 6);
}

#[test]
fn review_signale_les_sauts_la_tessiture_et_les_harmoniques() {
    let bac = Bac::new("review");
    let document = json!({
        "tuning": [40, 45, 50, 55, 59, 64],
        "beatsPerBar": 4,
        "cellMs": 125.0,
        "notes": [
            {"cell": 0, "string": 0, "fret": 3},
            {"cell": 8, "string": 1, "fret": 12},
            {"cell": 8, "string": 2, "fret": 30}
        ]
    });
    std::fs::write(
        bac.path().join("tablature.json"),
        serde_json::to_vec_pretty(&document).expect("sérialisation"),
    )
    .expect("écriture du document");
    let mut serveur = Serveur::new(bac.path(), &[]);
    serveur.initialize();

    let revue = contenu(&serveur.tool("review", json!({"dir": "."})));
    assert_eq!(revue["counts"]["main"], 1, "{revue}");
    assert_eq!(revue["counts"]["tessiture"], 1, "{revue}");
    assert_eq!(revue["counts"]["harmonique"], 1, "{revue}");
    let issues = revue["issues"].as_array().expect("issues");
    assert!(
        issues
            .iter()
            .any(|issue| issue["kind"] == json!("main") && issue["shift"] == json!(9)),
        "{revue}"
    );
    assert!(
        issues
            .iter()
            .any(|issue| issue["kind"] == json!("tessiture") && issue["fret"] == json!(30)),
        "{revue}"
    );
}

#[test]
fn refuse_les_traversals_et_les_bornes() {
    let bac = Bac::new("refus");
    bac.fixture();
    let mut serveur = Serveur::new(bac.path(), &[]);
    serveur.initialize();

    for chemin in ["../", "/etc", "sous-dossier/../../.."] {
        let resultat = serveur.tool("tablature_read", json!({"dir": chemin}));
        let message = erreur(&resultat);
        assert!(
            message.contains("hors de l'espace de travail") || message.contains("introuvable"),
            "chemin {chemin} accepté : {message}"
        );
    }

    let frette = erreur(&serveur.tool(
        "tablature_set_note",
        json!({"dir": ".", "cell": 0, "string": 0, "fret": 30}),
    ));
    assert!(frette.contains("frette"), "{frette}");

    let corde = erreur(&serveur.tool(
        "tablature_set_note",
        json!({"dir": ".", "cell": 0, "string": 6, "fret": 3}),
    ));
    assert!(corde.contains("corde"), "{corde}");

    let case = erreur(&serveur.tool(
        "tablature_set_note",
        json!({"dir": ".", "cell": -1, "string": 0, "fret": 3}),
    ));
    assert!(case.contains("cellule"), "{case}");

    // La fixture n'a pas été modifiée par les appels refusés.
    let tout = contenu(&serveur.tool("tablature_read", json!({"dir": "."})));
    assert_eq!(tout["noteCount"], 6, "{tout}");
}

#[test]
fn erreurs_jsonrpc_propres() {
    let bac = Bac::new("erreurs");
    let mut serveur = Serveur::new(bac.path(), &[]);
    serveur.initialize();

    // JSON illisible : -32700 avec id null.
    serveur.send_line("{pas du json");
    let parse = serveur.read();
    assert_eq!(parse["error"]["code"], json!(-32700), "{parse}");
    assert_eq!(parse["id"], json!(null));

    // Requête non objet : -32600.
    serveur.send_line("[1, 2]");
    let invalid = serveur.read();
    assert_eq!(invalid["error"]["code"], json!(-32600), "{invalid}");

    // Méthode inconnue : -32601.
    let unknown = serveur.request("tools/ping", json!({}));
    assert_eq!(unknown["error"]["code"], json!(-32601), "{unknown}");
    assert!(unknown["result"].is_null());

    // Outil inconnu et params incomplets : -32602.
    let missing_tool = serveur.request("tools/call", json!({"name": "nope", "arguments": {}}));
    assert_eq!(
        missing_tool["error"]["code"],
        json!(-32602),
        "{missing_tool}"
    );
    let missing_params = serveur.request("tools/call", json!({}));
    assert_eq!(
        missing_params["error"]["code"],
        json!(-32602),
        "{missing_params}"
    );
    let bad_arguments = serveur.request("tools/call", json!({"name": "export", "arguments": 3}));
    assert_eq!(
        bad_arguments["error"]["code"],
        json!(-32602),
        "{bad_arguments}"
    );

    // Une notification ne reçoit jamais de réponse : le ping suivant arrive en premier.
    serveur
        .send_line(&json!({"jsonrpc": "2.0", "method": "notifications/initialized"}).to_string());
    serveur.send_line(&json!({"jsonrpc": "2.0", "method": "inconnue/notifiee"}).to_string());
    let pong = serveur.request("ping", json!({}));
    assert_eq!(pong["result"], json!({}), "{pong}");
}

#[test]
fn generate_remonte_l_erreur_du_cli_introuvable() {
    let bac = Bac::new("cli");
    // La source doit exister dans l'espace de travail pour que l'appel atteigne
    // le lancement du CLI.
    std::fs::write(bac.path().join("morceau.wav"), b"pas de l'audio").expect("source locale");
    let mut serveur = Serveur::new(
        bac.path(),
        &[("AUTO_SHEET_CLI", "/nonexistent/auto-sheet-cli")],
    );
    serveur.initialize();
    let resultat = serveur.tool(
        "generate",
        json!({"source": "morceau.wav", "out": "sortie"}),
    );
    let message = erreur(&resultat);
    assert!(message.contains("introuvable"), "{message}");
    assert!(message.contains("AUTO_SHEET_CLI"), "{message}");
}

#[test]
fn export_liste_les_fichiers_presents() {
    let bac = Bac::new("export");
    let dossier = bac.path().join("generation");
    std::fs::create_dir_all(&dossier).expect("dossier de génération");
    for nom in ["partition.musicxml", "tablature.pdf", "lecture.mid"] {
        std::fs::write(dossier.join(nom), b"x").expect("fichier d'export");
    }
    std::fs::write(dossier.join("manifest.json"), b"{}").expect("manifeste");
    let mut serveur = Serveur::new(bac.path(), &[]);
    serveur.initialize();

    let export = contenu(&serveur.tool("export", json!({"dir": "generation"})));
    assert_eq!(export["count"], 3, "{export}");
    assert!(export["exports"]["musicxml"].is_array(), "{export}");
    assert!(export["exports"]["pdf"].is_array(), "{export}");
    assert!(export["exports"]["midi"].is_array(), "{export}");
    assert!(export["exports"]["svg"].is_null(), "{export}");
    assert!(export["manifest"]
        .as_str()
        .is_some_and(|path| path.ends_with("manifest.json")));

    let filtre = contenu(&serveur.tool("export", json!({"dir": "generation", "format": "pdf"})));
    assert_eq!(filtre["count"], 1, "{filtre}");
    assert!(filtre["exports"]["pdf"].is_array(), "{filtre}");

    let inconnu = erreur(&serveur.tool("export", json!({"dir": "generation", "format": "epub"})));
    assert!(inconnu.contains("format inconnu"), "{inconnu}");
}
