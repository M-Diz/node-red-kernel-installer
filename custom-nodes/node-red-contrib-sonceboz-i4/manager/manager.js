module.exports = function (RED) {
    "use strict";

    const path = require("path");

    // Version du package Sonceboz, lue une fois au chargement de la node.
    let pkgVersion;
    try {
        pkgVersion = require(path.join(__dirname, "..", "package.json")).version;
    } catch (err) {
        pkgVersion = "inconnue";
    }

    function stripV(version) {
        return String(version).replace(/^v/, "");
    }

    function nodeRedVersion() {
        try {
            if (typeof RED.version === "function") {
                return stripV(RED.version());
            }
        } catch (err) { /* fallback ci-dessous */ }
        try {
            return stripV(require("node-red/package.json").version);
        } catch (err) {
            return "inconnue";
        }
    }

    // Table des commandes acceptees sur msg.payload.a.
    // Chaque handler recoit (node, msg) et retourne l'objet place dans msg.payload.r.
    const COMMANDS = {
        get_version: function () {
            return {
                node: stripV(process.version),
                "node-red": nodeRedVersion(),
                "node-sbz": pkgVersion
            };
        }
    };

    function ManagerNode(config) {
        RED.nodes.createNode(this, config);
        const node = this;

        node.on("input", function (msg, send, done) {
            const payload = msg && msg.payload;
            let response;

            if (payload !== null && typeof payload === "object" && !Array.isArray(payload) && typeof payload.a === "string") {
                const handler = COMMANDS[payload.a];
                if (handler) {
                    try {
                        response = Object.assign({}, payload, { r: handler(node, msg) });
                    } catch (err) {
                        response = Object.assign({}, payload, { e: "echec de la commande '" + payload.a + "' : " + err.message });
                    }
                } else {
                    response = Object.assign({}, payload, { e: "commande inconnue : " + payload.a });
                }
            } else {
                response = { e: "message non conforme : payload doit etre un objet avec une propriete 'a' (commande)" };
            }

            msg.payload = response;
            node.status({
                fill: response.e ? "yellow" : "green",
                shape: "dot",
                text: response.e ? response.e : "ok : " + (payload ? payload.a : "?")
            });
            send(msg);
            done();
        });

        node.on("close", function () {
            node.status({});
        });
    }

    RED.nodes.registerType("manager", ManagerNode, {
        defaults: {
            name: { value: "" }
        }
    });
};
