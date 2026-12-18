import Foundation

enum GatewayToolSchemas {
    static let uuidProp: [String: Any] = ["type": "string", "format": "uuid"]
    static let listIDProp: [String: Any] = ["type": "string", "minLength": 1, "maxLength": 256]
    static let reminderIDProp: [String: Any] = ["type": "string", "minLength": 1, "maxLength": 256]
    static let limitProp: [String: Any] = ["type": "integer", "minimum": 1, "maximum": 100]

    static func dateSchema() -> [String: Any] {
        let dateText: [String: Any] = ["type": "string", "pattern": "^[0-9]{4}-[0-9]{2}-[0-9]{2}$"]
        let clockText: [String: Any] = ["type": "string", "pattern": "^[0-9]{2}:[0-9]{2}(:[0-9]{2})?$"]
        let zoneText: [String: Any] = ["type": "string", "minLength": 1, "maxLength": 80, "description": "Explicit IANA timezone, such as Europe/Moscow."]
        let dateOnly: [String: Any] = ["type": "object", "properties": ["kind": ["type": "string", "const": "date"], "date": dateText], "required": ["kind", "date"], "additionalProperties": false]
        let floating: [String: Any] = ["type": "object", "properties": ["kind": ["type": "string", "const": "floating"], "date": dateText, "time": clockText], "required": ["kind", "date", "time"], "additionalProperties": false]
        let local: [String: Any] = ["type": "object", "properties": ["kind": ["type": "string", "const": "local"], "date": dateText, "time": clockText, "tzid": zoneText], "required": ["kind", "date", "time", "tzid"], "additionalProperties": false]
        return ["oneOf": [dateOnly, floating, local], "description": "Typed date: kind/date, kind/date/time, or kind/date/time/tzid."]
    }

    static func tool(
        _ name: String,
        _ description: String,
        properties: [String: Any],
        required: [String],
        readOnly: Bool,
        destructive: Bool = false
    ) -> [String: Any] {
        [
            "name": name,
            "description": description,
            "inputSchema": [
                "type": "object",
                "properties": properties,
                "required": required,
                "additionalProperties": false
            ],
            "annotations": [
                "readOnlyHint": readOnly,
                "destructiveHint": destructive,
                "idempotentHint": true,
                "openWorldHint": false
            ]
        ]
    }

    static func basicReminderTools() -> [[String: Any]] {
        [
            tool("reminders_health", "Check DotsGateway listener status; does not trigger Reminders access.", properties: [:], required: [], readOnly: true),
            tool("reminders_list", "Read at most 100 items from a locally selected list.", properties: ["listID": listIDProp, "limit": limitProp], required: ["listID"], readOnly: true),
            tool("reminders_read", "Read one item in a locally selected list by its exact ID.", properties: ["listID": listIDProp, "reminderID": reminderIDProp], required: ["listID", "reminderID"], readOnly: true)
        ]
    }

    static func richReminderTools(includeTree: Bool) -> [[String: Any]] {
        let ds = dateSchema()
        let str256: [String: Any] = ["type": "string", "minLength": 1, "maxLength": 256]
        let urlProp: [String: Any] = ["type": "string", "minLength": 1, "maxLength": 2048]
        let notesProp: [String: Any] = ["type": "string", "minLength": 1, "maxLength": 2000]
        let prioProp: [String: Any] = ["type": "integer", "minimum": 0, "maximum": 9]
        let alarmsProp: [String: Any] = ["type": "array", "items": ["type": "object"], "maxItems": 3]
        let recProp: [String: Any] = ["type": "array", "items": ["type": "object"], "maxItems": 1]
        let clearTrue: [String: Any] = ["type": "boolean", "const": true]

        let dateHint = #" For due or start, use a typed object: {"kind":"date","date":"2030-01-15"}, {"kind":"floating","date":"2030-01-15","time":"18:30:00"}, or {"kind":"local","date":"2030-01-15","time":"18:30:00","tzid":"Europe/Moscow"}."#

        var list: [[String: Any]] = []
        if includeTree {
            list.append(tool(
                "reminders_tree",
                "Read verified parent links, flags, tags, non-file attachment URLs, and file/photo attachment metadata in one approved Apple Reminders list.",
                properties: ["listID": listIDProp, "reminderID": reminderIDProp],
                required: ["listID"],
                readOnly: true
            ))
        }
        list.append(contentsOf: [
            tool("reminders_lists", "List approved Apple Reminders lists with writable flags.", properties: ["requestID": uuidProp], required: ["requestID"], readOnly: true),
            tool("reminders_list_page", "Read a page of reminders from an approved list.", properties: ["requestID": uuidProp, "listID": listIDProp, "after": str256, "limit": limitProp], required: ["requestID", "listID"], readOnly: true),
            tool("reminders_get_details", "Read full typed details of one reminder.", properties: ["requestID": uuidProp, "listID": listIDProp, "reminderID": reminderIDProp], required: ["requestID", "listID", "reminderID"], readOnly: true),
            tool("reminders_search", "Search reminders by title in an approved list.", properties: ["requestID": uuidProp, "listID": listIDProp, "query": str256, "after": str256, "limit": limitProp], required: ["requestID", "listID", "query"], readOnly: true),
            tool("reminders_create", "Create a reminder in a writable approved list." + dateHint, properties: [
                "requestID": uuidProp, "listID": listIDProp, "title": str256,
                "due": ds, "start": ds, "notes": notesProp, "url": urlProp,
                "priority": prioProp, "alarms": alarmsProp, "recurrence": recProp
            ], required: ["requestID", "listID", "title"], readOnly: false),
            tool("reminders_update", "Update a reminder in a writable approved list. Omit fields to keep unchanged; send clearDue/clearStart/clearNotes/clearURL:true to clear." + dateHint, properties: [
                "requestID": uuidProp, "listID": listIDProp, "reminderID": reminderIDProp, "revision": str256,
                "title": str256, "due": ds, "start": ds, "notes": notesProp, "url": urlProp,
                "priority": prioProp, "alarms": alarmsProp, "recurrence": recProp,
                "clearDue": clearTrue, "clearStart": clearTrue, "clearNotes": clearTrue, "clearURL": clearTrue
            ], required: ["requestID", "listID", "reminderID", "revision"], readOnly: false),
            tool("reminders_complete", "Mark a reminder completed.", properties: ["requestID": uuidProp, "listID": listIDProp, "reminderID": reminderIDProp, "revision": str256], required: ["requestID", "listID", "reminderID", "revision"], readOnly: false),
            tool("reminders_resume", "Mark a completed reminder incomplete again.", properties: ["requestID": uuidProp, "listID": listIDProp, "reminderID": reminderIDProp, "revision": str256], required: ["requestID", "listID", "reminderID", "revision"], readOnly: false),
            tool("reminders_move", "Move one non-repeating standalone reminder between two writable lists.", properties: ["requestID": uuidProp, "listID": listIDProp, "reminderID": reminderIDProp, "revision": str256, "destinationListID": listIDProp], required: ["requestID", "listID", "reminderID", "revision", "destinationListID"], readOnly: false)
        ])
        return list
    }

    static func deleteTools() -> [[String: Any]] {
        let str256: [String: Any] = ["type": "string", "minLength": 1, "maxLength": 256]
        let boolTrue: [String: Any] = ["type": "boolean", "const": true]
        return [
            tool(
                "reminders_prepare_chat_delete",
                "Prepare one exact standalone reminder for deletion; returns a 5-minute challenge without changing anything.",
                properties: ["requestID": uuidProp, "creationRequestID": uuidProp, "listID": listIDProp, "reminderID": reminderIDProp, "revision": str256, "expectedTitle": str256],
                required: ["requestID", "creationRequestID", "listID", "reminderID", "revision", "expectedTitle"],
                readOnly: true
            ),
            tool(
                "reminders_confirm_chat_delete",
                "Permanently delete the exact standalone reminder in this challenge after explicit owner confirmation.",
                properties: ["challengeID": uuidProp, "ownerConfirmed": boolTrue, "acknowledgeUnverifiedRecovery": boolTrue],
                required: ["challengeID", "ownerConfirmed", "acknowledgeUnverifiedRecovery"],
                readOnly: false,
                destructive: true
            ),
            tool(
                "reminders_prepare_tree_delete",
                "Inspect one reminder and list every item that deletion would remove (standalone_only or entire_branch). Returns a 5-minute challenge.",
                properties: ["requestID": uuidProp, "listID": listIDProp, "reminderID": reminderIDProp, "revision": str256, "expectedTitle": str256, "scope": ["type": "string", "enum": ["standalone_only", "entire_branch"]]],
                required: ["requestID", "listID", "reminderID", "revision", "expectedTitle", "scope"],
                readOnly: true
            ),
            tool(
                "reminders_confirm_tree_delete",
                "Permanently delete the exact prepared reminder or branch leaf-to-root after explicit owner confirmation.",
                properties: ["challengeID": uuidProp, "ownerConfirmed": boolTrue, "acknowledgeUnverifiedRecovery": boolTrue],
                required: ["challengeID", "ownerConfirmed", "acknowledgeUnverifiedRecovery"],
                readOnly: false,
                destructive: true
            )
        ]
    }

    static func musicTools() -> [[String: Any]] {
        [
            tool("music_status", "Read current Music playback status without opening Music.", properties: ["requestID": uuidProp], required: ["requestID"], readOnly: true),
            tool("music_play", "Resume existing Music playback only when explicitly asked.", properties: ["requestID": uuidProp], required: ["requestID"], readOnly: false),
            tool("music_pause", "Pause current Music playback only when explicitly asked.", properties: ["requestID": uuidProp], required: ["requestID"], readOnly: false),
            tool("music_next", "Skip once to the next track only when explicitly asked.", properties: ["requestID": uuidProp], required: ["requestID"], readOnly: false)
        ]
    }

    static func calendarTools() -> [[String: Any]] {
        let str256: [String: Any] = ["type": "string", "minLength": 1, "maxLength": 256]
        let notesProp: [String: Any] = ["type": "string", "maxLength": 2000]
        return [
            tool(
                "calendar_list",
                "List or search Apple Calendar events on this Mac in a date window (defaults to today + 7 days).",
                properties: [
                    "requestID": uuidProp,
                    "startISO": str256,
                    "endISO": str256,
                    "calendarName": str256,
                    "query": str256,
                    "limit": limitProp
                ],
                required: [],
                readOnly: true
            ),
            tool(
                "calendar_create",
                "Create a new Apple Calendar event on this Mac. startISO is required (ISO-8601); endISO defaults to +1 hour.",
                properties: [
                    "requestID": uuidProp,
                    "title": str256,
                    "startISO": str256,
                    "endISO": str256,
                    "calendarName": str256,
                    "location": str256,
                    "notes": notesProp,
                    "isAllDay": ["type": "boolean"],
                    "alarmMinutes": ["type": "integer", "minimum": 0, "maximum": 10080]
                ],
                required: ["title", "startISO"],
                readOnly: false
            ),
            tool(
                "calendar_update",
                "Update an existing Apple Calendar event identified by eventID or titleQuery.",
                properties: [
                    "requestID": uuidProp,
                    "eventID": str256,
                    "titleQuery": str256,
                    "newTitle": str256,
                    "startISO": str256,
                    "endISO": str256,
                    "location": str256,
                    "notes": notesProp,
                    "isAllDay": ["type": "boolean"],
                    "clearLocation": ["type": "boolean"],
                    "clearNotes": ["type": "boolean"]
                ],
                required: [],
                readOnly: false
            )
        ]
    }

    static func fileTools() -> [[String: Any]] {
        let s: [String: Any] = ["type": "string", "minLength": 1, "maxLength": 1024]
        return [
            tool("file_metadata", "Read metadata and local/iCloud residency for one relative path inside an approved folder alias.", properties: ["requestID": uuidProp, "alias": s, "path": s], required: ["requestID", "alias", "path"], readOnly: true),
            tool("file_find", "Find literal matching names inside an approved folder alias.", properties: ["requestID": uuidProp, "alias": s, "query": s, "folder": s], required: ["requestID", "alias", "query"], readOnly: true),
            tool("file_search", "Recursively search file and folder names under one approved folder alias (folders end with /).", properties: ["requestID": uuidProp, "alias": s, "query": s, "folder": s], required: ["requestID", "alias", "query"], readOnly: true),
            tool("file_search_all", "Recursively search file and folder names across all approved folder aliases (folders end with /).", properties: ["requestID": uuidProp, "query": s], required: ["requestID", "query"], readOnly: true),
            tool("file_read_text", "Read a small local UTF-8 text file (up to 48 KiB) from an approved folder alias.", properties: ["requestID": uuidProp, "alias": s, "path": s], required: ["requestID", "alias", "path"], readOnly: true)
        ]
    }

    static func diagnosticsTools() -> [[String: Any]] {
        [
            tool("diagnostics_audio_output", "Read the current default audio output category (not its name or ID).", properties: ["requestID": uuidProp], required: ["requestID"], readOnly: true),
            tool("diagnostics_recent_events", "Count predefined Music or audio event categories in a bounded lookback.", properties: [
                "requestID": uuidProp,
                "topic": ["type": "string", "enum": ["music", "audio", "music_network"]],
                "window": ["type": "string", "enum": ["5m", "15m"]]
            ], required: ["requestID", "topic", "window"], readOnly: true)
        ]
    }

    static let portraitEmotions = [
        "smile", "coySmile", "shySmile", "wink", "winkRight", "kiss", "airKiss",
        "curious", "dreamy", "surprised", "flustered", "skeptical", "stifledLaugh",
        "sly", "pout", "eyeRoll", "thinking", "laugh", "sleepy", "stern", "angry",
        "smirk", "annoyed", "plead", "awe", "bored",
        "nod", "shakeHead", "sigh", "sad", "sneeze"
    ]

    static func companionTools() -> [[String: Any]] {
        let motions = ["inspect", "typing", "painting", "thinking", "wave", "nod", "hop", "bow", "double_blink", "tilt", "eye_smile", "pirouette", "backflip", "skillet", "comet", "doze", "heart", "music", "coffee"]
        let styles = ["note", "praise", "reminder", "important", "result"]
        let magsafeModes = ["system", "off", "green", "orange", "flash", "blink-slow", "blink-fast", "blink-off"]
        let accessories = ["none", "halo", "crown", "bow", "glasses", "sprout", "tiara", "wings"]
        let skins = ["obsidian", "ceramic", "copper", "smoked"]
        let eyeColors = ["ice", "mint", "lavender", "amber", "rose", "coral"]
        let reactions = ["heart", "wave", "confetti", "coffee", "music", "sparkle", "hug", "fire", "sleep", "cheer", "bonk", "kiss", "star", "thumbsup", "clap", "laugh", "blush", "rocket", "party", "sad", "wink", "crown", "flower", "cat"]

        return [
            tool("companion_show_card", "Show a floating visor notification card near the desktop companion.", properties: [
                "requestID": uuidProp,
                "text": ["type": "string", "minLength": 1, "maxLength": 240],
                "style": ["type": "string", "enum": styles],
                "filename": ["type": "string", "minLength": 1, "maxLength": 240],
                "speak": ["type": "boolean"]
            ], required: ["text"], readOnly: false),
            tool("companion_wink", "Animate a quick wink on the companion.", properties: ["requestID": uuidProp], required: [], readOnly: false),
            tool("companion_confetti", "Play a celebratory confetti burst around the companion.", properties: ["requestID": uuidProp], required: [], readOnly: false),
            tool("companion_show", "Show the desktop companion window if hidden.", properties: ["requestID": uuidProp], required: [], readOnly: false),
            tool("companion_hide", "Hide the desktop companion window.", properties: ["requestID": uuidProp], required: [], readOnly: false),
            tool("companion_animate", "Play a named 3D animation on the companion.", properties: ["requestID": uuidProp, "effect": ["type": "string", "enum": motions]], required: ["effect"], readOnly: false),
            tool("companion_emotion", "Trigger one facial expression on the active Live Portrait, without showing a card or switching portraits.", properties: [
                "requestID": uuidProp,
                "emotion": ["type": "string", "enum": portraitEmotions]
            ], required: ["emotion"], readOnly: false),
            tool("companion_speak", "Speak a short phrase aloud via the companion's configured TTS voice.", properties: ["requestID": uuidProp, "text": ["type": "string", "minLength": 1, "maxLength": 400], "instructions": ["type": "string", "minLength": 1, "maxLength": 240]], required: ["text"], readOnly: false),
            tool("companion_pomodoro", "Control the companion's Pomodoro timer.", properties: [
                "requestID": uuidProp,
                "action": ["type": "string", "enum": ["start", "stop", "pause", "resume", "skip", "config"]],
                "workMinutes": ["type": "integer", "minimum": 1, "maximum": 180],
                "breakMinutes": ["type": "integer", "minimum": 1, "maximum": 60],
                "longBreakMinutes": ["type": "integer", "minimum": 1, "maximum": 90],
                "periods": ["type": "integer", "minimum": 1, "maximum": 12],
                "showTimer": ["type": "boolean"]
            ], required: [], readOnly: false),
            tool("companion_timer", "Start, pause, resume, or stop a quick countdown timer HUD.", properties: [
                "requestID": uuidProp,
                "action": ["type": "string", "enum": ["start", "stop", "pause", "resume"]],
                "seconds": ["type": "integer", "minimum": 5, "maximum": 43200],
                "label": ["type": "string", "minLength": 1, "maxLength": 60]
            ], required: ["action"], readOnly: false),
            tool("companion_dnd", "Enable or disable Do Not Disturb mode on the companion.", properties: [
                "requestID": uuidProp,
                "action": ["type": "string", "enum": ["on", "off"]],
                "minutes": ["type": "integer", "minimum": 1, "maximum": 1440]
            ], required: ["action"], readOnly: false),
            tool("companion_magsafe", "Set the MacBook MagSafe 3 LED mode.", properties: [
                "requestID": uuidProp,
                "mode": ["type": "string", "enum": magsafeModes],
                "minutes": ["type": "integer", "minimum": 1, "maximum": 1440]
            ], required: ["mode"], readOnly: false),
            tool("companion_select_pet", "Switch the active custom pet or customize skin/eyes/accessory.", properties: [
                "requestID": uuidProp,
                "id": ["type": "string", "maxLength": 48],
                "accessory": ["type": "string", "enum": accessories],
                "skin": ["type": "string", "enum": skins],
                "eyeColor": ["type": "string", "enum": eyeColors]
            ], required: [], readOnly: false),
            tool("companion_shelf", "Add or clear files/text items in the companion's Drop Shelf.", properties: [
                "requestID": uuidProp,
                "action": ["type": "string", "enum": ["add", "clear"]],
                "paths": ["type": "array", "items": ["type": "string", "minLength": 1, "maxLength": 1024], "maxItems": 20],
                "text": ["type": "string", "minLength": 1, "maxLength": 2000],
                "title": ["type": "string", "minLength": 1, "maxLength": 120]
            ], required: [], readOnly: false),
            tool("companion_petlink", "Send a reaction, chat message, or file via Pet Link.", properties: [
                "requestID": uuidProp,
                "action": ["type": "string", "enum": ["reaction", "message", "file", "open_chat"]],
                "reaction": ["type": "string", "enum": reactions],
                "text": ["type": "string", "minLength": 1, "maxLength": 500],
                "target": ["type": "string", "minLength": 1, "maxLength": 120],
                "filePath": ["type": "string", "minLength": 1, "maxLength": 1024],
                "caption": ["type": "string", "minLength": 1, "maxLength": 240]
            ], required: ["action"], readOnly: false),
            tool("companion_clean_mode", "Toggle Screen Clean Mode on the companion.", properties: [
                "requestID": uuidProp,
                "action": ["type": "string", "enum": ["on", "off", "toggle"]],
                "seconds": ["type": "integer", "minimum": 5, "maximum": 300]
            ], required: ["action"], readOnly: false),
            tool("companion_status", "Read the companion's last displayed receipt, Pomodoro state, and installed custom pets.", properties: [:], required: [], readOnly: true),
            tool("companion_list_pets", "List all custom pets installed for Dots Companion.", properties: [:], required: [], readOnly: true),
            tool("companion_save_pet", "Create or update a custom 3D pet JSON definition and optionally activate it.", properties: [
                "id": ["type": "string", "minLength": 1, "maxLength": 36],
                "name": ["type": "string", "minLength": 1, "maxLength": 40],
                "accessory": ["type": "string", "enum": accessories],
                "accessories": ["type": "array", "items": ["type": "string", "enum": accessories]],
                "body": ["type": "object"],
                "ears": ["type": "object"],
                "visor": ["type": "object"],
                "forehead": ["type": "object"],
                "outfit": ["type": "object"],
                "arms": ["type": "object"],
                "parts": ["type": "array", "items": ["type": "object"]],
                "activate": ["type": "boolean"]
            ], required: ["id", "name"], readOnly: false)
        ]
    }
}
