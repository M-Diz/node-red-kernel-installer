module.exports = function (RED) {
    "use strict";

    const fs = require("fs");
    const path = require("path");

    const FILENAME = "global-back.json";
    const VERSION = "0.1.0";

    // Serialisation protegee : tentative standard d'abord, puis replacer de secours
    // pour les valeurs cycliques, BigInt, fonctions, RegExp (l'export ne doit jamais echouer
    // sur un contenu exotique du contexte global).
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

    // Ecriture atomique : temporaire + fsync, relecture et validation JSON du temporaire,
    // puis rename par-dessus la cible. En cas d'echec a chaque etape, la cible precedente
    // reste intacte et le temporaire est supprime.
    function atomicWrite(targetPath, jsonString) {
        const tmpPath = targetPath + "." + process.pid + "." + Date.now() + ".tmp";
        let fd;
        try {
            fd = fs.openSync(tmpPath, "w");
            fs.writeFileSync(fd, jsonString, "utf8");
            fs.fsyncSync(fd);
        } finally {
            if (fd !== undefined) {
                try { fs.closeSync(fd); } catch (err) { /* deja ferme */ }
            }
        }
        try {
            const readBack = fs.readFileSync(tmpPath, "utf8");
            if (readBack !== jsonString) {
                throw new Error("relecture du fichier temporaire differente du contenu ecrit");
            }
            JSON.parse(readBack); // garantit un JSON valide avant de remplacer la cible
            fs.renameSync(tmpPath, targetPath);
        } catch (err) {
            try { fs.unlinkSync(tmpPath); } catch (err2) { /* rien de plus a faire */ }
            throw err;
        }
    }

    function GlobalExportNode(config) {
        RED.nodes.createNode(this, config);
        const node = this;

        node.on("input", function (msg, send, done) {
            const globalCtx = node.context().global;
            const startedAt = Date.now();

            Promise.resolve(globalCtx.keys()).then(function (keys) {
                return Promise.all(keys.map(function (key) {
                    return Promise.resolve(globalCtx.get(key)).then(function (value) {
                        return [key, value];
                    });
                }));
            }).then(function (entries) {
                const data = {};
                for (const entry of entries) {
                    data[entry[0]] = entry[1];
                }
                const payload = {
                    exportedAt: new Date().toISOString(),
                    exporterVersion: VERSION,
                    keyCount: entries.length,
                    data: data
                };
                const json = stringifySafe(payload);
                const targetPath = path.join(RED.settings.userDir || ".", FILENAME);
                atomicWrite(targetPath, json);

                const bytes = Buffer.byteLength(json, "utf8");
                node.status({
                    fill: "green",
                    shape: "dot",
                    text: entries.length + " cles exportees (" + bytes + " o)"
                });
                send(msg);
                done();
            }).catch(function (err) {
                node.status({ fill: "red", shape: "ring", text: "echec export : " + err.message });
                done(err);
            });
        });

        node.on("close", function () {
            node.status({});
        });
    }

    RED.nodes.registerType("global-export", GlobalExportNode, {
        defaults: {
            name: { value: "" }
        }
    });
};
