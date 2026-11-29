module.exports = function (RED) {
    "use strict";

    const fs = require("fs");
    const path = require("path");

    const FILENAME = "global-back.json";

    // Meme serialisation protegee que global-export, pour comparer les valeurs
    // lues du contexte a celles du fichier.
    function stringifySafe(value) {
        try {
            return JSON.stringify(value);
        } catch (err) {
            const seen = new WeakSet();
            return JSON.stringify(value, function (key, v) {
                if (typeof v === "bigint") { return v.toString(); }
                if (typeof v === "function") { return "[Function]"; }
                if (v instanceof RegExp) { return v.toString(); }
                if (typeof v === "object" && v !== null) {
                    if (seen.has(v)) { return "[Circular]"; }
                    seen.add(v);
                }
                return v;
            });
        }
    }

    // Validation stricte du format produit par global-export.
    // Leve une erreur descriptible si le fichier n'est pas conforme : dans ce cas
    // le contexte global n'est jamais modifie.
    function validateExport(parsed) {
        if (parsed === null || typeof parsed !== "object" || Array.isArray(parsed)) {
            throw new Error("racine du fichier non conforme (objet attendu)");
        }
        if (typeof parsed.exporterVersion !== "string" || parsed.exporterVersion.length === 0) {
            throw new Error("en-tete exporterVersion manquant : fichier non produit par global-export");
        }
        if (typeof parsed.exportedAt !== "string" || isNaN(Date.parse(parsed.exportedAt))) {
            throw new Error("en-tete exportedAt manquant ou invalide");
        }
        if (!Number.isInteger(parsed.keyCount) || parsed.keyCount < 0) {
            throw new Error("en-tete keyCount manquant ou invalide");
        }
        if (parsed.data === null || typeof parsed.data !== "object" || Array.isArray(parsed.data)) {
            throw new Error("section data manquante ou invalide");
        }
        const actual = Object.keys(parsed.data).length;
        if (actual !== parsed.keyCount) {
            throw new Error("incoherence keyCount : en-tete=" + parsed.keyCount + ", data=" + actual + " cles (fichier tronque ou corrompu)");
        }
        return parsed.data;
    }

    // Lecture + validation complete du fichier AVANT toute modification du contexte.
    function readAndValidate(targetPath) {
        let raw;
        try {
            raw = fs.readFileSync(targetPath, "utf8");
        } catch (err) {
            if (err && err.code === "ENOENT") {
                throw new Error("fichier introuvable : " + targetPath);
            }
            throw new Error("lecture impossible : " + (err && err.message));
        }
        let parsed;
        try {
            parsed = JSON.parse(raw);
        } catch (err) {
            throw new Error("JSON invalide : " + (err && err.message));
        }
        return validateExport(parsed);
    }

    function GlobalImportNode(config) {
        RED.nodes.createNode(this, config);
        const node = this;

        node.on("input", function (msg, send, done) {
            const globalCtx = node.context().global;
            const targetPath = path.join(RED.settings.userDir || ".", FILENAME);

            Promise.resolve().then(function () {
                return readAndValidate(targetPath);
            }).then(function (data) {
                // Phase 1 : poser toutes les cles du fichier. Aucune suppression
                // tant que toutes les nouvelles valeurs ne sont pas en place :
                // un echec ici laisse le contexte precedent en grande partie intact
                // et un nouvel import complete l'application.
                const keys = Object.keys(data);
                let chain = Promise.resolve();
                for (const key of keys) {
                    chain = chain.then(function () {
                        return Promise.resolve(globalCtx.set(key, data[key]));
                    });
                }
                return chain.then(function () { return keys; });
            }).then(function (keys) {
                // Phase 2 : supprimer les cles actuelles absentes du fichier
                // (remplacement total).
                const keep = new Set(keys);
                return Promise.resolve(globalCtx.keys()).then(function (currentKeys) {
                    let chain = Promise.resolve();
                    for (const key of currentKeys) {
                        if (!keep.has(key)) {
                            chain = chain.then(function () {
                                return Promise.resolve(globalCtx.set(key, undefined));
                            });
                        }
                    }
                    return chain;
                }).then(function () { return keys; });
            }).then(function (keys) {
                // Phase 3 : verification — relire chaque cle depuis le contexte et
                // la comparer a la valeur du fichier ; verifier aussi qu'aucune cle
                // superflue ne subsiste. Tout ecart = erreur (statut rouge).
                return Promise.resolve(globalCtx.keys()).then(function (finalKeys) {
                    const expected = readAndValidate(targetPath);
                    let chain = Promise.resolve();
                    for (const key of Object.keys(expected)) {
                        chain = chain.then(function () {
                            return Promise.resolve(globalCtx.get(key)).then(function (value) {
                                if (stringifySafe(value) !== stringifySafe(expected[key])) {
                                    throw new Error("verification : la cle '" + key + "' ne correspond pas au fichier apres import");
                                }
                            });
                        });
                    }
                    const fileKeys = new Set(Object.keys(expected));
                    const leftover = finalKeys.filter(function (k) { return !fileKeys.has(k); });
                    if (leftover.length > 0) {
                        throw new Error("verification : cles non supprimees : " + leftover.join(", "));
                    }
                    return Object.keys(expected).length;
                });
            }).then(function (count) {
                node.status({ fill: "green", shape: "dot", text: count + " cles importees" });
                send(msg);
                done();
            }).catch(function (err) {
                node.status({ fill: "red", shape: "ring", text: "echec import : " + err.message });
                done(err);
            });
        });

        node.on("close", function () {
            node.status({});
        });
    }

    RED.nodes.registerType("global-import", GlobalImportNode, {
        defaults: {
            name: { value: "" }
        }
    });
};
