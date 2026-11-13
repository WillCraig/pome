import Foundation

/// Unsigned shortcut plist. The filename `Pome Notes Checklists.shortcut` is the library name.
/// Import opens Shortcuts.app once. Later runs use `shortcuts run` and do not open that app.
public enum NotesShortcut {
    /// Static Notes lookup. The shortcut input is data. This source does not contain a note id or item text.
    public static let lookupScript: String = """
on run {input, parameters}
    set raw to input as text
    if class of input is list then set raw to (item 1 of input) as text
    set noteID to paragraph 1 of raw
    if noteID is "" then error "note_not_found"
    tell application "Notes"
        try
            set matched to note id noteID
        on error number -1728
            error "note_not_found"
        end try
        if matched is missing value then error "note_not_found"
        return matched
    end tell
end run
"""

    public static func failureMessage(exitCode: Int32, output: String, errorText: String) -> String? {
        let combined = output + "\n" + errorText
        if combined.contains("note_not_found") {
            return "note_not_found: the shortcut did not find a note with this id."
        }
        if exitCode != 0 {
            let detail = errorText.trimmingCharacters(in: .whitespacesAndNewlines)
            if detail.isEmpty { return "shortcuts run failed." }
            return "shortcuts run failed. " + String(detail.prefix(240))
        }
        return nil
    }

    public static let bundledPlist: String = """
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>WFWorkflowActions</key>
	<array>
		<dict>
			<key>WFWorkflowActionIdentifier</key>
			<string>is.workflow.actions.comment</string>
			<key>WFWorkflowActionParameters</key>
			<dict>
				<key>WFCommentActionText</key>
				<string>Pome Notes Checklists. Input is four lines from pm: note id (x-coredata id), item text, kind (checklist or markdown), and state (checked or unchecked). The shortcut looks the note up by that id and stops with note_not_found when Notes has no such note. It does not search by title. checklist uses Append Checklist Item and, when state is checked, Set Checklist Items Checked. markdown uses Append to Note with Interpret as Markdown. The id lookup is one Notes Apple Event. This shortcut does not open Shortcuts.</string>
			</dict>
		</dict>
		<dict>
			<key>WFWorkflowActionIdentifier</key>
			<string>is.workflow.actions.text.split</string>
			<key>WFWorkflowActionParameters</key>
			<dict>
				<key>UUID</key>
				<string>11111111-1111-4111-8111-111111111111</string>
				<key>WFTextSeparator</key>
				<string>New Lines</string>
				<key>text</key>
				<dict>
					<key>Value</key>
					<dict>
						<key>attachmentsByRange</key>
						<dict>
							<key>{0, 1}</key>
							<dict>
								<key>Type</key>
								<string>ExtensionInput</string>
							</dict>
						</dict>
						<key>string</key>
						<string>￼</string>
					</dict>
					<key>WFSerializationType</key>
					<string>WFTextTokenString</string>
				</dict>
			</dict>
		</dict>
		<dict>
			<key>WFWorkflowActionIdentifier</key>
			<string>is.workflow.actions.getitemfromlist</string>
			<key>WFWorkflowActionParameters</key>
			<dict>
				<key>UUID</key>
				<string>22222222-2222-4222-8222-222222222222</string>
				<key>WFInput</key>
				<dict>
					<key>Value</key>
					<dict>
						<key>OutputName</key>
						<string>Split Text</string>
						<key>OutputUUID</key>
						<string>11111111-1111-4111-8111-111111111111</string>
						<key>Type</key>
						<string>ActionOutput</string>
					</dict>
					<key>WFSerializationType</key>
					<string>WFTextTokenAttachment</string>
				</dict>
				<key>WFItemIndex</key>
				<integer>1</integer>
				<key>WFItemSpecifier</key>
				<string>Item At Index</string>
			</dict>
		</dict>
		<dict>
			<key>WFWorkflowActionIdentifier</key>
			<string>is.workflow.actions.runapplescript</string>
			<key>WFWorkflowActionParameters</key>
			<dict>
				<key>Script</key>
				<string>on run {input, parameters}
    set raw to input as text
    if class of input is list then set raw to (item 1 of input) as text
    set noteID to paragraph 1 of raw
    if noteID is "" then error "note_not_found"
    tell application "Notes"
        try
            set matched to note id noteID
        on error number -1728
            error "note_not_found"
        end try
        if matched is missing value then error "note_not_found"
        return matched
    end tell
end run</string>
				<key>UUID</key>
				<string>33333333-3333-4333-8333-333333333333</string>
			</dict>
		</dict>
		<dict>
			<key>WFWorkflowActionIdentifier</key>
			<string>is.workflow.actions.getitemfromlist</string>
			<key>WFWorkflowActionParameters</key>
			<dict>
				<key>UUID</key>
				<string>44444444-4444-4444-8444-444444444444</string>
				<key>WFInput</key>
				<dict>
					<key>Value</key>
					<dict>
						<key>OutputName</key>
						<string>Split Text</string>
						<key>OutputUUID</key>
						<string>11111111-1111-4111-8111-111111111111</string>
						<key>Type</key>
						<string>ActionOutput</string>
					</dict>
					<key>WFSerializationType</key>
					<string>WFTextTokenAttachment</string>
				</dict>
				<key>WFItemIndex</key>
				<integer>2</integer>
				<key>WFItemSpecifier</key>
				<string>Item At Index</string>
			</dict>
		</dict>
		<dict>
			<key>WFWorkflowActionIdentifier</key>
			<string>is.workflow.actions.getitemfromlist</string>
			<key>WFWorkflowActionParameters</key>
			<dict>
				<key>UUID</key>
				<string>55555555-5555-4555-8555-555555555555</string>
				<key>WFInput</key>
				<dict>
					<key>Value</key>
					<dict>
						<key>OutputName</key>
						<string>Split Text</string>
						<key>OutputUUID</key>
						<string>11111111-1111-4111-8111-111111111111</string>
						<key>Type</key>
						<string>ActionOutput</string>
					</dict>
					<key>WFSerializationType</key>
					<string>WFTextTokenAttachment</string>
				</dict>
				<key>WFItemIndex</key>
				<integer>3</integer>
				<key>WFItemSpecifier</key>
				<string>Item At Index</string>
			</dict>
		</dict>
		<dict>
			<key>WFWorkflowActionIdentifier</key>
			<string>is.workflow.actions.getitemfromlist</string>
			<key>WFWorkflowActionParameters</key>
			<dict>
				<key>UUID</key>
				<string>66666666-6666-4666-8666-666666666666</string>
				<key>WFInput</key>
				<dict>
					<key>Value</key>
					<dict>
						<key>OutputName</key>
						<string>Split Text</string>
						<key>OutputUUID</key>
						<string>11111111-1111-4111-8111-111111111111</string>
						<key>Type</key>
						<string>ActionOutput</string>
					</dict>
					<key>WFSerializationType</key>
					<string>WFTextTokenAttachment</string>
				</dict>
				<key>WFItemIndex</key>
				<integer>4</integer>
				<key>WFItemSpecifier</key>
				<string>Item At Index</string>
			</dict>
		</dict>
		<dict>
			<key>WFWorkflowActionIdentifier</key>
			<string>is.workflow.actions.conditional</string>
			<key>WFWorkflowActionParameters</key>
			<dict>
				<key>GroupingIdentifier</key>
				<string>88888888-8888-4888-8888-888888888888</string>
				<key>WFCondition</key>
				<string>Equals</string>
				<key>WFConditionalActionString</key>
				<string>checklist</string>
				<key>WFControlFlowMode</key>
				<integer>0</integer>
				<key>WFInput</key>
				<dict>
					<key>Value</key>
					<dict>
						<key>OutputName</key>
						<string>Item from List</string>
						<key>OutputUUID</key>
						<string>55555555-5555-4555-8555-555555555555</string>
						<key>Type</key>
						<string>ActionOutput</string>
					</dict>
					<key>WFSerializationType</key>
					<string>WFTextTokenAttachment</string>
				</dict>
			</dict>
		</dict>
		<dict>
			<key>WFWorkflowActionIdentifier</key>
			<string>com.apple.Notes.CreateChecklistItemLinkAction</string>
			<key>WFWorkflowActionParameters</key>
			<dict>
				<key>AppIntentDescriptor</key>
				<dict>
					<key>ActionRequiresAppInstallation</key>
					<true/>
					<key>AppIntentIdentifier</key>
					<string>CreateChecklistItemLinkAction</string>
					<key>BundleIdentifier</key>
					<string>com.apple.mobilenotes</string>
					<key>Name</key>
					<string>Notes</string>
					<key>TeamIdentifier</key>
					<string>0000000000</string>
				</dict>
				<key>UUID</key>
				<string>77777777-7777-4777-8777-777777777777</string>
				<key>name</key>
				<dict>
					<key>Value</key>
					<dict>
						<key>attachmentsByRange</key>
						<dict>
							<key>{0, 1}</key>
							<dict>
								<key>OutputName</key>
								<string>Item from List</string>
								<key>OutputUUID</key>
								<string>44444444-4444-4444-8444-444444444444</string>
								<key>Type</key>
								<string>ActionOutput</string>
							</dict>
						</dict>
						<key>string</key>
						<string>￼</string>
					</dict>
					<key>WFSerializationType</key>
					<string>WFTextTokenString</string>
				</dict>
				<key>noteEntity</key>
				<dict>
					<key>Value</key>
					<dict>
						<key>OutputName</key>
						<string>Run AppleScript</string>
						<key>OutputUUID</key>
						<string>33333333-3333-4333-8333-333333333333</string>
						<key>Type</key>
						<string>ActionOutput</string>
					</dict>
					<key>WFSerializationType</key>
					<string>WFTextTokenAttachment</string>
				</dict>
			</dict>
		</dict>
		<dict>
			<key>WFWorkflowActionIdentifier</key>
			<string>is.workflow.actions.conditional</string>
			<key>WFWorkflowActionParameters</key>
			<dict>
				<key>GroupingIdentifier</key>
				<string>99999999-9999-4999-8999-999999999999</string>
				<key>WFCondition</key>
				<string>Equals</string>
				<key>WFConditionalActionString</key>
				<string>checked</string>
				<key>WFControlFlowMode</key>
				<integer>0</integer>
				<key>WFInput</key>
				<dict>
					<key>Value</key>
					<dict>
						<key>OutputName</key>
						<string>Item from List</string>
						<key>OutputUUID</key>
						<string>66666666-6666-4666-8666-666666666666</string>
						<key>Type</key>
						<string>ActionOutput</string>
					</dict>
					<key>WFSerializationType</key>
					<string>WFTextTokenAttachment</string>
				</dict>
			</dict>
		</dict>
		<dict>
			<key>WFWorkflowActionIdentifier</key>
			<string>com.apple.Notes.SetChecklistItemCheckedLinkActionv2</string>
			<key>WFWorkflowActionParameters</key>
			<dict>
				<key>AppIntentDescriptor</key>
				<dict>
					<key>ActionRequiresAppInstallation</key>
					<true/>
					<key>AppIntentIdentifier</key>
					<string>SetChecklistItemCheckedLinkActionv2</string>
					<key>BundleIdentifier</key>
					<string>com.apple.mobilenotes</string>
					<key>Name</key>
					<string>Notes</string>
					<key>TeamIdentifier</key>
					<string>0000000000</string>
				</dict>
				<key>changeOperation</key>
				<string>check</string>
				<key>entities</key>
				<dict>
					<key>Value</key>
					<dict>
						<key>OutputName</key>
						<string>Append Checklist Item</string>
						<key>OutputUUID</key>
						<string>77777777-7777-4777-8777-777777777777</string>
						<key>Type</key>
						<string>ActionOutput</string>
					</dict>
					<key>WFSerializationType</key>
					<string>WFTextTokenAttachment</string>
				</dict>
				<key>note</key>
				<dict>
					<key>Value</key>
					<dict>
						<key>OutputName</key>
						<string>Run AppleScript</string>
						<key>OutputUUID</key>
						<string>33333333-3333-4333-8333-333333333333</string>
						<key>Type</key>
						<string>ActionOutput</string>
					</dict>
					<key>WFSerializationType</key>
					<string>WFTextTokenAttachment</string>
				</dict>
			</dict>
		</dict>
		<dict>
			<key>WFWorkflowActionIdentifier</key>
			<string>is.workflow.actions.conditional</string>
			<key>WFWorkflowActionParameters</key>
			<dict>
				<key>GroupingIdentifier</key>
				<string>99999999-9999-4999-8999-999999999999</string>
				<key>WFControlFlowMode</key>
				<integer>2</integer>
			</dict>
		</dict>
		<dict>
			<key>WFWorkflowActionIdentifier</key>
			<string>is.workflow.actions.conditional</string>
			<key>WFWorkflowActionParameters</key>
			<dict>
				<key>GroupingIdentifier</key>
				<string>88888888-8888-4888-8888-888888888888</string>
				<key>WFControlFlowMode</key>
				<integer>1</integer>
			</dict>
		</dict>
		<dict>
			<key>WFWorkflowActionIdentifier</key>
			<string>com.apple.Notes.AppendToNoteLinkAction</string>
			<key>WFWorkflowActionParameters</key>
			<dict>
				<key>AppIntentDescriptor</key>
				<dict>
					<key>ActionRequiresAppInstallation</key>
					<true/>
					<key>AppIntentIdentifier</key>
					<string>AppendToNoteLinkAction</string>
					<key>BundleIdentifier</key>
					<string>com.apple.mobilenotes</string>
					<key>Name</key>
					<string>Notes</string>
					<key>TeamIdentifier</key>
					<string>0000000000</string>
				</dict>
				<key>UUID</key>
				<string>AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA</string>
				<key>entity</key>
				<dict>
					<key>Value</key>
					<dict>
						<key>OutputName</key>
						<string>Run AppleScript</string>
						<key>OutputUUID</key>
						<string>33333333-3333-4333-8333-333333333333</string>
						<key>Type</key>
						<string>ActionOutput</string>
					</dict>
					<key>WFSerializationType</key>
					<string>WFTextTokenAttachment</string>
				</dict>
				<key>ignoreWhitespace</key>
				<false/>
				<key>interpretAsMarkdown</key>
				<true/>
				<key>operation</key>
				<string>append</string>
				<key>text</key>
				<dict>
					<key>Value</key>
					<dict>
						<key>attachmentsByRange</key>
						<dict>
							<key>{0, 1}</key>
							<dict>
								<key>OutputName</key>
								<string>Item from List</string>
								<key>OutputUUID</key>
								<string>44444444-4444-4444-8444-444444444444</string>
								<key>Type</key>
								<string>ActionOutput</string>
							</dict>
						</dict>
						<key>string</key>
						<string>￼</string>
					</dict>
					<key>WFSerializationType</key>
					<string>WFTextTokenString</string>
				</dict>
			</dict>
		</dict>
		<dict>
			<key>WFWorkflowActionIdentifier</key>
			<string>is.workflow.actions.conditional</string>
			<key>WFWorkflowActionParameters</key>
			<dict>
				<key>GroupingIdentifier</key>
				<string>88888888-8888-4888-8888-888888888888</string>
				<key>WFControlFlowMode</key>
				<integer>2</integer>
			</dict>
		</dict>
		<dict>
			<key>WFWorkflowActionIdentifier</key>
			<string>is.workflow.actions.gettext</string>
			<key>WFWorkflowActionParameters</key>
			<dict>
				<key>Script</key>
				<string>on run {input, parameters}
    set raw to input as text
    if class of input is list then set raw to (item 1 of input) as text
    set noteID to paragraph 1 of raw
    if noteID is "" then error "note_not_found"
    tell application "Notes"
        try
            set matched to note id noteID
        on error number -1728
            error "note_not_found"
        end try
        if matched is missing value then error "note_not_found"
        return matched
    end tell
end run</string>
				<key>UUID</key>
				<string>BBBBBBBB-BBBB-4BBB-8BBB-BBBBBBBBBBBB</string>
				<key>WFTextActionText</key>
				<string>converted</string>
			</dict>
		</dict>
	</array>
	<key>WFWorkflowClientRelease</key>
	<string>2700</string>
	<key>WFWorkflowClientVersion</key>
	<string>2700.0.4</string>
	<key>WFWorkflowHasOutputFallback</key>
	<false/>
	<key>WFWorkflowHasShortcutInputVariables</key>
	<true/>
	<key>WFWorkflowIcon</key>
	<dict>
		<key>WFWorkflowIconGlyphNumber</key>
		<integer>59511</integer>
		<key>WFWorkflowIconStartColor</key>
		<integer>431817727</integer>
	</dict>
	<key>WFWorkflowImportQuestions</key>
	<array/>
	<key>WFWorkflowInputContentItemClasses</key>
	<array>
		<string>WFStringContentItem</string>
	</array>
	<key>WFWorkflowMinimumClientVersion</key>
	<integer>1113</integer>
	<key>WFWorkflowMinimumClientVersionString</key>
	<string>1113</string>
	<key>WFWorkflowOutputContentItemClasses</key>
	<array>
		<string>WFStringContentItem</string>
	</array>
	<key>WFWorkflowTypes</key>
	<array/>
</dict>
</plist>
"""
}
