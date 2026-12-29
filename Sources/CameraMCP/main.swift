import CameraCore
import Foundation

// Claude starts this small helper and talks to it over standard input and output (MCP).
// It passes each request to the Camera Control app and returns the answer. It has no camera code itself.

let look: [String: Any] = ["readOnlyHint": true, "openWorldHint": false],
    act: [String: Any] = ["readOnlyHint": false, "destructiveHint": false, "openWorldHint": false]
let settingFields: [String: Any] = [
    "preset": [
        "type": "string",
        "description":
            "Name of one of the user's saved presets, as listed by camera_status. Applied first, before any other setting given here.",
    ],
    "film_simulation": ["type": "string", "description": "For example Classic Neg., Classic Chrome, Provia, Acros, Reala Ace"],
    "white_balance": ["type": "string", "description": "For example Auto, Daylight, Shade, Incandescent"],
    "iso": ["type": "string", "description": "For example 400, or Auto ≤6400"],
    "flash": ["type": "string", "description": "On or Off"],
    "self_timer": ["type": "string", "description": "Off, 2 s or 10 s"],
    "exposure": ["type": "number", "minimum": -3, "maximum": 3, "description": "Exposure compensation in stops, in thirds"],
]
let focusFields: [String: Any] = [
    "focus": [
        "type": "string", "enum": ["auto", "spot", "face"],
        "description":
            "auto: the camera decides. spot: focus at x, y and shoot only if it is in focus. face: focus on the face in view and shoot only if it is in focus. Left out, the app's current choice is used.",
    ],
    "x": ["type": "number", "minimum": 0, "maximum": 1, "description": "Spot, from the left edge"],
    "y": ["type": "number", "minimum": 0, "maximum": 1, "description": "Spot, from the top edge"],
]
func object(_ fields: [String: Any], required: [String] = []) -> [String: Any] {
    ["type": "object", "properties": fields, "required": required, "additionalProperties": false]
}

let tools: [[String: Any]] = [
    [
        "name": "camera_status", "title": "Check the camera", "annotations": look, "inputSchema": object([:]),
        "description":
            "Whether the camera is connected and how, its battery, shots left, current settings and the values each setting accepts.",
    ],
    [
        "name": "see_live_view", "title": "Look through the camera", "annotations": look, "inputSchema": object([:]),
        "description": "The picture the camera sees right now. Only works while live view is open in the app.",
    ],
    [
        "name": "take_photo", "title": "Take a photo", "annotations": act, "inputSchema": object(focusFields),
        "description":
            "Takes one photo now. With live view open it can focus first and returns a small preview. Otherwise it uses Bluetooth: the camera focuses by itself, there is no preview, and the Mac stays online.",
    ],
    [
        "name": "change_settings", "title": "Change camera settings", "annotations": act, "inputSchema": object(settingFields),
        "description": "Changes one or more settings. Only works while live view is open. Without it, use photo_session.",
    ],
    [
        "name": "photo_session", "title": "Take photos with live view", "annotations": act,
        "description":
            "Opens live view, takes 1 to 10 photos with the settings and focus given for each, closes live view and returns previews. The Mac uses the camera's Wi-Fi meanwhile, so its internet pauses for about a minute or more: tell the user before starting. Settings stay as the last shot left them. If live view is already open it is used and left open.",
        "inputSchema": object(
            [
                "shots": [
                    "type": "array", "minItems": 1, "maxItems": 10,
                    "items": object(
                        settingFields.merging(focusFields) { a, _ in a }.merging([
                            "wait_seconds": [
                                "type": "number", "minimum": 0, "maximum": 60, "description": "Pause before this shot",
                            ]
                        ]) { a, _ in a }),
                ]
            ], required: ["shots"]),
    ],
]

func ask(_ tool: String, _ arguments: [String: Any]) -> ControlLink.Reply {
    for attempt in 0..<20 {
        do { return try ControlLink.ask(tool, arguments) } catch ControlLink.Problem.notRunning {
            if attempt == 0 {
                let open = Process(); open.executableURL = URL(fileURLWithPath: "/usr/bin/open");
                open.arguments = ["-g", "-b", "local.cameracontrol.app"]
                open.standardOutput = FileHandle.nullDevice; open.standardError = FileHandle.nullDevice
                try? open.run(); open.waitUntilExit()
            }
            Thread.sleep(forTimeInterval: 0.5)
        } catch {
            return .init(
                "Camera Control stopped answering before it finished. Ask the user to check the app, and check camera_status before trying again.",
                failed: true)
        }
    }
    return .init(
        "Can't reach Camera Control. Ask the user to open the app and turn on Claude at the top of its window.", failed: true)
}

// camera-mcp call <tool> [json]: the same thing by hand, saving pictures to a temporary folder.
if CommandLine.arguments.count >= 3, CommandLine.arguments[1] == "call" {
    let args =
        CommandLine.arguments.count > 3
        ? (try? JSONSerialization.jsonObject(with: Data(CommandLine.arguments[3].utf8))) as? [String: Any] : [:]
    guard let args else { print("The third part must be a JSON object."); exit(2) }
    let r = ask(CommandLine.arguments[2], args)
    print(r.text)
    for (i, d) in r.images.enumerated() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("camera-\(getpid())-\(i + 1).jpg")
        try? d.write(to: url); print(url.path)
    }
    exit(r.failed ? 1 : 0)
}

let writing = NSLock()
func say(_ message: [String: Any]) {
    guard let d = try? JSONSerialization.data(withJSONObject: message.merging(["jsonrpc": "2.0"]) { a, _ in a }) else { return }
    writing.lock(); FileHandle.standardOutput.write(d + [10]); writing.unlock()
}

let running = DispatchGroup()
while let line = readLine() {
    guard let m = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], let method = m["method"] as? String,
        let id = m["id"]
    else { continue }
    let params = m["params"] as? [String: Any] ?? [:]
    switch method {
    case "initialize":
        let known = ["2024-11-05", "2025-03-26", "2025-06-18", "2025-11-25"], wanted = params["protocolVersion"] as? String ?? ""
        say([
            "id": id,
            "result": [
                "protocolVersion": known.contains(wanted) ? wanted : "2025-06-18",
                "capabilities": ["tools": [:] as [String: Any]],
                "serverInfo": ["name": "camera-control", "title": "Camera Control", "version": "0.4"],
                "instructions":
                    "Controls the user's Fujifilm camera through the Camera Control app on this Mac. Start with camera_status. Take photos only when the user asks for one.",
            ] as [String: Any],
        ])
    case "ping": say(["id": id, "result": [:] as [String: Any]])
    case "tools/list": say(["id": id, "result": ["tools": tools]])
    case "tools/call":
        guard let name = params["name"] as? String, tools.contains(where: { $0["name"] as? String == name }) else {
            say(["id": id, "error": ["code": -32602, "message": "There is no such tool"]]); continue
        }
        let arguments = params["arguments"] as? [String: Any] ?? [:]
        running.enter()
        Thread.detachNewThread {  // a photo session is long, and Claude may still ping meanwhile
            let r = ask(name, arguments)
            let pictures = r.images.map { ["type": "image", "mimeType": "image/jpeg", "data": $0.base64EncodedString()] }
            say([
                "id": id,
                "result": ["content": [["type": "text", "text": r.text]] + pictures, "isError": r.failed] as [String: Any],
            ])
            running.leave()
        }
    default: say(["id": id, "error": ["code": -32601, "message": "Not supported"]])
    }
}
running.wait()
