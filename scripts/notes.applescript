-- Static AppleScriptObjC bridge. JSON is stdin data, never interpolated into code.
-- Compile only: osacompile -o /tmp/notes.scpt scripts/notes.applescript
use framework "Foundation"
use scripting additions

property NSString : a reference to current application's NSString
property NSMutableDictionary : a reference to current application's NSMutableDictionary
property NSMutableArray : a reference to current application's NSMutableArray
property NSJSONSerialization : a reference to current application's NSJSONSerialization
property NSNull : a reference to current application's NSNull

on run argv
    try
        if (count argv) is 0 then
            set inputData to current application's NSFileHandle's fileHandleWithStandardInput()'s readDataToEndOfFile()
        else if (count argv) is 1 then
            -- Direct JSON argument remains available for manual developer use.
            set inputText to NSString's stringWithString:(item 1 of argv)
            set inputData to inputText's dataUsingEncoding:(current application's NSUTF8StringEncoding)
        else
            my failWith("INVALID_ARGUMENT", "Expected JSON on stdin or one JSON argument.")
        end if
        set {requestData, jsonError} to NSJSONSerialization's JSONObjectWithData:inputData options:0 |error|:(reference)
        if requestData is missing value then my failWith("INVALID_ARGUMENT", "Request is not valid JSON.")
        if not (requestData's isKindOfClass:(current application's NSDictionary)) as boolean then my failWith("INVALID_ARGUMENT", "Request must be a JSON object.")
        set operationName to my requiredText(requestData, "operation")
        set resultData to my dispatchRequest(operationName, requestData)
        set responseData to NSMutableDictionary's dictionary()
        responseData's setObject:true forKey:"ok"
        responseData's setObject:resultData forKey:"data"
        return my jsonText(responseData)
    on error errorMessage number errorNumber
        set errorCode to "NOTES_ERROR"
        if errorNumber is -1743 then set errorCode to "AUTOMATION_DENIED"
        if errorNumber is -1712 then set errorCode to "TIMEOUT"
        if errorNumber is -600 then set errorCode to "APP_UNAVAILABLE"
        if errorNumber is -30001 then
            set delimiterIndex to offset of ": " in errorMessage
            if delimiterIndex > 0 then
                set errorCode to text 1 thru (delimiterIndex - 1) of errorMessage
                set errorMessage to text (delimiterIndex + 2) thru -1 of errorMessage
            end if
        end if
        set detailData to NSMutableDictionary's dictionary()
        detailData's setObject:errorCode forKey:"code"
        detailData's setObject:errorMessage forKey:"message"
        detailData's setObject:errorNumber forKey:"apple_event_error"
        set responseData to NSMutableDictionary's dictionary()
        responseData's setObject:false forKey:"ok"
        responseData's setObject:detailData forKey:"error"
        return my jsonText(responseData)
    end try
end run

on dispatchRequest(operationName, requestData)
    if operationName is "notes_list_accounts" then return my listAccounts()
    if operationName is "notes_list_folders" then return my listFolders(requestData)
    if operationName is "notes_create_folder" then return my createFolder(requestData)
    if operationName is "notes_update_folder" then return my updateFolder(requestData)
    if operationName is "notes_delete_folder" then return my deleteFolder(requestData)
    if operationName is "notes_list_notes" then return my listNotes(requestData)
    if operationName is "notes_get_note" then return my noteData(my findNote(my requiredText(requestData, "note_id")), true)
    if operationName is "notes_create_note" then return my createNote(requestData)
    if operationName is "notes_update_note" then return my updateNote(requestData, false)
    if operationName is "notes_append_note" then return my updateNote(requestData, true)
    if operationName is "notes_move_note" then return my moveNote(requestData)
    if operationName is "notes_delete_note" then return my deleteNote(requestData)
    if operationName is "notes_export_note" then return my exportNote(requestData)
    my failWith("UNKNOWN_OPERATION", "Unknown Notes operation: " & operationName)
end dispatchRequest

on listAccounts()
    set outputData to NSMutableArray's array()
    tell application "Notes" to set accountRefs to every account
    repeat with accountRef in accountRefs
        set entryData to NSMutableDictionary's dictionary()
        tell application "Notes"
            set objectID to id of accountRef
            set objectName to name of accountRef
            set isUpgraded to upgraded of accountRef
            set defaultFolderID to id of default folder of accountRef
        end tell
        entryData's setObject:objectID forKey:"id"
        entryData's setObject:objectName forKey:"name"
        entryData's setObject:isUpgraded forKey:"upgraded"
        entryData's setObject:defaultFolderID forKey:"default_folder_id"
        outputData's addObject:entryData
    end repeat
    return my collectionResult("accounts", outputData)
end listAccounts

on listFolders(requestData)
    set outputData to NSMutableArray's array()
    set seenIDs to NSMutableDictionary's dictionary()
    set requestedAccount to my optionalText(requestData, "account_id")
    set requestedParent to my optionalText(requestData, "parent_folder_id")
    if requestedParent is not missing value then
        set parentRef to my findFolder(requestedParent)
        if requestedAccount is not missing value then
            if my owningAccountID(parentRef) is not requestedAccount then my failWith("INVALID_ARGUMENT", "Parent folder does not belong to account_id.")
        end if
        tell application "Notes" to set childRefs to every folder of parentRef
        repeat with childRef in childRefs
            set childData to my folderData(childRef)
            outputData's addObject:childData
        end repeat
    else
        if requestedAccount is not missing value then
            set accountRefs to {my findAccount(requestedAccount)}
        else
            tell application "Notes" to set accountRefs to every account
        end if
        repeat with accountRef in accountRefs
            tell application "Notes" to set childRefs to every folder of accountRef
            repeat with childRef in childRefs
                my collectFolderTree(childRef, outputData, seenIDs)
            end repeat
        end repeat
    end if
    return my collectionResult("folders", outputData)
end listFolders

on collectFolderTree(folderRef, outputData, seenIDs)
    tell application "Notes" to set folderID to id of folderRef
    if (seenIDs's objectForKey:folderID) is not missing value then return
    seenIDs's setObject:true forKey:folderID
    outputData's addObject:(my folderData(folderRef))
    tell application "Notes" to set childRefs to every folder of folderRef
    repeat with childRef in childRefs
        my collectFolderTree(childRef, outputData, seenIDs)
    end repeat
end collectFolderTree

on createFolder(requestData)
    set requestedAccount to my requiredText(requestData, "account_id")
    set newName to my requiredText(requestData, "name")
    set parentID to my optionalText(requestData, "parent_folder_id")
    if parentID is missing value then
        set parentRef to my findAccount(requestedAccount)
    else
        set parentRef to my findFolder(parentID)
        my requireFolderWritable(parentRef)
        if my owningAccountID(parentRef) is not requestedAccount then my failWith("INVALID_ARGUMENT", "Parent folder does not belong to account_id.")
    end if
    tell application "Notes" to set folderRef to make new folder at parentRef with properties {name:newName}
    return my folderData(folderRef)
end createFolder

on updateFolder(requestData)
    set folderRef to my findFolder(my requiredText(requestData, "folder_id"))
    my requireFolderWritable(folderRef)
    set newName to my requiredText(requestData, "name")
    tell application "Notes" to set name of folderRef to newName
    return my folderData(folderRef)
end updateFolder

on deleteFolder(requestData)
    set folderID to my requiredText(requestData, "folder_id")
    set folderRef to my findFolder(folderID)
    my requireFolderWritable(folderRef)
    -- Refuse cascades containing protected notes or shared child folders.
    my requireFolderTreeWritable(folderRef)
    tell application "Notes" to delete folderRef
    set outputData to NSMutableDictionary's dictionary()
    outputData's setObject:folderID forKey:"id"
    outputData's setObject:true forKey:"deleted"
    return outputData
end deleteFolder

on requireFolderTreeWritable(folderRef)
    my requireFolderWritable(folderRef)
    tell application "Notes"
        set childNotes to every note of folderRef
        set childFolders to every folder of folderRef
    end tell
    repeat with noteRef in childNotes
        my requireNoteWritable(noteRef)
    end repeat
    repeat with childRef in childFolders
        my requireFolderTreeWritable(childRef)
    end repeat
end requireFolderTreeWritable

on listNotes(requestData)
    set accountID to my optionalText(requestData, "account_id")
    set folderID to my optionalText(requestData, "folder_id")
    set queryText to my optionalText(requestData, "query")
    set includeBody to my optionalBoolean(requestData, "include_body", false)
    if folderID is not missing value then
        set folderRef to my findFolder(folderID)
        if accountID is not missing value then
            if my owningAccountID(folderRef) is not accountID then my failWith("INVALID_ARGUMENT", "folder_id does not belong to account_id.")
        end if
        tell application "Notes" to set noteRefs to every note of folderRef
    else if accountID is not missing value then
        set accountRef to my findAccount(accountID)
        tell application "Notes" to set noteRefs to every note of accountRef
    else
        tell application "Notes" to set noteRefs to every note
    end if
    set outputData to NSMutableArray's array()
    repeat with noteRef in noteRefs
        set matchesQuery to true
        if queryText is not missing value and queryText is not "" then
            tell application "Notes"
                set noteTitle to name of noteRef
                set isLocked to password protected of noteRef
            end tell
            set matchesQuery to my containsText(noteTitle, queryText)
            if not matchesQuery and not isLocked then
                tell application "Notes" to set searchText to plaintext of noteRef
                set matchesQuery to my containsText(searchText, queryText)
            end if
        end if
        if matchesQuery then outputData's addObject:(my noteData(noteRef, includeBody))
    end repeat
    return my collectionResult("notes", outputData)
end listNotes

on createNote(requestData)
    set folderRef to my findFolder(my requiredText(requestData, "folder_id"))
    my requireFolderWritable(folderRef)
    set noteTitle to my requiredText(requestData, "title")
    set contentHTML to my optionalText(requestData, "body_html")
    if contentHTML is missing value then set contentHTML to ""
    my requireBasicHTML(contentHTML)
    set completeHTML to my titleHTML(noteTitle) & contentHTML
    tell application "Notes" to set noteRef to make new note at folderRef with properties {body:completeHTML}
    return my noteData(noteRef, true)
end createNote

on updateNote(requestData, isAppend)
    set noteRef to my findNote(my requiredText(requestData, "note_id"))
    my requireNoteWritable(noteRef)
    my requireExpectedModification(noteRef, requestData)
    set newTitle to my optionalText(requestData, "title")
    set newBody to my optionalText(requestData, "body_html")
    if newBody is not missing value then my requireBasicHTML(newBody)
    if isAppend then
        if newBody is missing value then my failWith("INVALID_ARGUMENT", "Append requires body_html or body_text.")
        set existingHTML to my requireBodyWritable(noteRef)
        -- "" & copies Foundation text into AppleScript text. Notes rejects the other form with -1700.
        set newHTML to "" & my appendHTML(existingHTML, newBody)
        my requireExpectedModification(noteRef, requestData)
        try
            tell application "Notes" to set body of noteRef to newHTML
        on error firstMessage number firstNumber
            -- Some Notes builds accept only an explicit html/body document, and some accept only the inner fragment.
            set wrapped to "<html><body>" & my bodyInner(existingHTML) & "\n" & (newBody as text) & "</body></html>"
            try
                tell application "Notes" to set body of noteRef to ("" & wrapped)
            on error secondMessage number secondNumber
                error ("set_body " & firstNumber & " then " & secondNumber) number secondNumber
            end try
        end try
    else
        if newTitle is missing value and newBody is missing value then my failWith("INVALID_ARGUMENT", "Update requires title, body_html, or body_text.")
        if newBody is not missing value then
            my requireBodyWritable(noteRef)
            if newTitle is missing value then
                tell application "Notes" to set newTitle to name of noteRef
            end if
            set newHTML to "" & (my titleHTML(newTitle) & newBody)
            my requireExpectedModification(noteRef, requestData)
            tell application "Notes" to set body of noteRef to newHTML
        else
            -- Use the writable name property. Never round-trip the body for a title change.
            tell application "Notes" to set name of noteRef to newTitle
        end if
    end if
    return my noteData(noteRef, true)
end updateNote

on moveNote(requestData)
    set noteRef to my findNote(my requiredText(requestData, "note_id"))
    set folderRef to my findFolder(my requiredText(requestData, "folder_id"))
    my requireNoteWritable(noteRef)
    my requireFolderWritable(folderRef)
    tell application "Notes" to set sourceFolder to container of noteRef
    -- Cross-account moves can discard unsupported content or fail partway through.
    if my owningAccountID(sourceFolder) is not my owningAccountID(folderRef) then my failWith("UNSUPPORTED_OPERATION", "Cross-account note moves are not supported; use Notes manually.")
    tell application "Notes" to move noteRef to folderRef
    return my noteData(noteRef, false)
end moveNote

on deleteNote(requestData)
    set noteID to my requiredText(requestData, "note_id")
    set noteRef to my findNote(noteID)
    my requireNoteWritable(noteRef)
    tell application "Notes" to delete noteRef
    set outputData to NSMutableDictionary's dictionary()
    outputData's setObject:noteID forKey:"id"
    outputData's setObject:true forKey:"deleted"
    return outputData
end deleteNote

on exportNote(requestData)
    set noteRef to my findNote(my requiredText(requestData, "note_id"))
    set outputFormat to my requiredText(requestData, "format")
    tell application "Notes"
        if password protected of noteRef then my failWith("LOCKED_NOTE", "Password-protected notes cannot be exported by this bridge.")
        set noteID to id of noteRef
        set noteTitle to name of noteRef
    end tell
    if outputFormat is "html" then
        tell application "Notes" to set noteContent to body of noteRef
    else if outputFormat is "text" then
        tell application "Notes" to set noteContent to plaintext of noteRef
    else
        my failWith("INVALID_ARGUMENT", "format must be html or text.")
    end if
    set outputData to NSMutableDictionary's dictionary()
    outputData's setObject:noteID forKey:"id"
    outputData's setObject:noteTitle forKey:"title"
    outputData's setObject:outputFormat forKey:"format"
    outputData's setObject:noteContent forKey:"content"
    return outputData
end exportNote

on noteData(noteRef, includeBody)
    tell application "Notes"
        set noteID to id of noteRef
        set noteTitle to name of noteRef
        set folderRef to container of noteRef
        set folderID to id of folderRef
        set createdDate to creation date of noteRef
        set modifiedDate to modification date of noteRef
        set isLocked to password protected of noteRef
        set isShared to shared of noteRef
    end tell
    set outputData to NSMutableDictionary's dictionary()
    outputData's setObject:noteID forKey:"id"
    outputData's setObject:noteTitle forKey:"title"
    outputData's setObject:folderID forKey:"folder_id"
    outputData's setObject:(my owningAccountID(folderRef)) forKey:"account_id"
    outputData's setObject:(my isoDate(createdDate)) forKey:"created"
    outputData's setObject:(my isoDate(modifiedDate)) forKey:"modified"
    outputData's setObject:isLocked forKey:"locked"
    outputData's setObject:isShared forKey:"shared"
    if includeBody then
        outputData's setObject:(not isLocked) forKey:"body_accessible"
        if not isLocked then
            tell application "Notes"
                set noteHTML to body of noteRef
                set noteText to plaintext of noteRef
                set attachmentRefs to every attachment of noteRef
            end tell
            outputData's setObject:noteHTML forKey:"body_html"
            outputData's setObject:noteText forKey:"body_text"
            set attachmentsData to NSMutableArray's array()
            repeat with attachmentRef in attachmentRefs
                attachmentsData's addObject:(my attachmentData(attachmentRef))
            end repeat
            outputData's setObject:attachmentsData forKey:"attachments"
        end if
    end if
    return outputData
end noteData

on attachmentData(attachmentRef)
    set outputData to NSMutableDictionary's dictionary()
    tell application "Notes"
        set attachmentID to id of attachmentRef
        set attachmentName to name of attachmentRef
        set contentID to content identifier of attachmentRef
        set isShared to shared of attachmentRef
        set createdDate to creation date of attachmentRef
        set modifiedDate to modification date of attachmentRef
    end tell
    outputData's setObject:attachmentID forKey:"id"
    outputData's setObject:attachmentName forKey:"name"
    outputData's setObject:contentID forKey:"content_identifier"
    outputData's setObject:isShared forKey:"shared"
    outputData's setObject:(my isoDate(createdDate)) forKey:"created"
    outputData's setObject:(my isoDate(modifiedDate)) forKey:"modified"
    try
        tell application "Notes" to set attachmentURL to URL of attachmentRef
        if attachmentURL is not missing value then outputData's setObject:attachmentURL forKey:"url"
    end try
    return outputData
end attachmentData

on folderData(folderRef)
    tell application "Notes"
        set folderID to id of folderRef
        set folderName to name of folderRef
        set parentRef to container of folderRef
        set parentID to id of parentRef
        set isShared to shared of folderRef
        set parentClass to class of parentRef
    end tell
    set outputData to NSMutableDictionary's dictionary()
    outputData's setObject:folderID forKey:"id"
    outputData's setObject:folderName forKey:"name"
    outputData's setObject:(my owningAccountID(folderRef)) forKey:"account_id"
    outputData's setObject:isShared forKey:"shared"
    tell application "Notes"
        if parentClass is folder then
            outputData's setObject:parentID forKey:"parent_folder_id"
        else
            outputData's setObject:(NSNull's |null|()) forKey:"parent_folder_id"
        end if
    end tell
    return outputData
end folderData

on owningAccountID(folderRef)
    set parentRef to folderRef
    repeat 100 times
        tell application "Notes"
            if class of parentRef is account then return id of parentRef
            set parentRef to container of parentRef
        end tell
    end repeat
    my failWith("NOTES_ERROR", "Folder hierarchy exceeds the supported depth.")
end owningAccountID

on findAccount(targetID)
    try
        tell application "Notes"
            set accountRef to account id targetID
            if id of accountRef is targetID then return accountRef
        end tell
    on error errorMessage number errorNumber
        if errorNumber is -1743 or errorNumber is -1712 or errorNumber is -600 then error errorMessage number errorNumber
        if errorNumber is not -1728 then error errorMessage number errorNumber
    end try
    my failWith("NOT_FOUND", "Account ID was not found: " & targetID)
end findAccount

on findFolder(targetID)
    try
        tell application "Notes"
            set folderRef to folder id targetID
            if id of folderRef is targetID then return folderRef
        end tell
    on error errorMessage number errorNumber
        if errorNumber is -1743 or errorNumber is -1712 or errorNumber is -600 then error errorMessage number errorNumber
        if errorNumber is not -1728 then error errorMessage number errorNumber
    end try
    my failWith("NOT_FOUND", "Folder ID was not found: " & targetID)
end findFolder

on findNote(targetID)
    try
        tell application "Notes"
            set noteRef to note id targetID
            if id of noteRef is targetID then return noteRef
        end tell
    on error errorMessage number errorNumber
        if errorNumber is -1743 or errorNumber is -1712 or errorNumber is -600 then error errorMessage number errorNumber
        if errorNumber is not -1728 then error errorMessage number errorNumber
    end try
    my failWith("NOT_FOUND", "Note ID was not found: " & targetID)
end findNote

on requireFolderWritable(folderRef)
    set parentRef to folderRef
    repeat 100 times
        tell application "Notes"
            if class of parentRef is account then return
            if shared of parentRef then my failWith("SHARED_CONTENT", "Shared folders and their contents cannot be changed by this bridge.")
            set parentRef to container of parentRef
        end tell
    end repeat
    my failWith("NOTES_ERROR", "Folder hierarchy exceeds the supported depth.")
end requireFolderWritable

on requireNoteWritable(noteRef)
    tell application "Notes"
        if password protected of noteRef then my failWith("LOCKED_NOTE", "Password-protected notes cannot be changed by this bridge.")
        if shared of noteRef then my failWith("SHARED_CONTENT", "Shared notes cannot be changed by this bridge.")
        set folderRef to container of noteRef
    end tell
    my requireFolderWritable(folderRef)
end requireNoteWritable

on requireBodyWritable(noteRef)
    tell application "Notes" to set attachmentCount to count of attachments of noteRef
    if attachmentCount > 0 then my failWith("UNSUPPORTED_CONTENT", "Body edits are refused for notes with attachments to prevent loss. Title-only updates use the name property.")
    tell application "Notes" to set existingHTML to body of noteRef
    my requireBasicHTML(existingHTML)
    return existingHTML
end requireBodyWritable

on requireBasicHTML(inputHTML)
    set violationReason to my basicHTMLViolation(inputHTML)
    if violationReason is not missing value then my failWith("UNSUPPORTED_CONTENT", "Body edits require plain/basic formatted content. " & violationReason & " Use Notes for this content; title-only updates do not rewrite the body.")
end requireBasicHTML

-- Pure Foundation helper: no Notes Apple Events. The whitelist intentionally
-- rejects unknown markup, classes, native state attributes, tables, and media.
-- It detects observable unsupported HTML, not hidden Notes database features.
on basicHTMLViolation(inputHTML)
    set htmlText to NSString's stringWithString:inputHTML
    set allowedTags to {"html", "body", "div", "p", "br", "h1", "h2", "h3", "h4", "h5", "h6", "b", "strong", "i", "em", "u", "s", "strike", "del", "span", "font", "a", "blockquote", "ul", "ol", "li"}
    set allowedAttributes to {"style", "href", "title", "color", "face", "size", "start", "type", "dir", "align"}
    set allowedStyles to {"font-family", "font-size", "font-style", "font-weight", "font-variant", "text-decoration", "text-decoration-line", "text-align", "text-indent", "color", "background-color", "line-height", "vertical-align", "white-space", "letter-spacing", "word-spacing", "tab-size", "margin", "margin-top", "margin-bottom", "margin-left", "margin-right", "padding", "padding-top", "padding-bottom", "padding-left", "padding-right", "list-style", "list-style-type", "direction", "unicode-bidi"}
    set {tagExpression, regexError} to current application's NSRegularExpression's regularExpressionWithPattern:"<(?:(?:\"[^\"]*\")|(?:'[^']*')|[^'\">])*>" options:0 |error|:(reference)
    set {prefixExpression, regexError} to current application's NSRegularExpression's regularExpressionWithPattern:"^<\\s*(/?)\\s*([A-Za-z][A-Za-z0-9]*)\\b" options:0 |error|:(reference)
    set {attributeExpression, regexError} to current application's NSRegularExpression's regularExpressionWithPattern:"^\\s*([A-Za-z][A-Za-z0-9_-]*)\\s*=\\s*(\"[^\"]*\"|'[^']*')" options:0 |error|:(reference)
    set {nativeExpression, regexError} to current application's NSRegularExpression's regularExpressionWithPattern:"(?i)(?:\\bcid\\s*:|\\bx-apple-|apple-(?:dash-list|numbered-list|checklist|todo|to-do))" options:0 |error|:(reference)
    set allowedListStyles to {"disc", "circle", "square", "decimal", "lower-alpha", "upper-alpha", "lower-roman", "upper-roman"}
    set whitespaceSet to current application's NSCharacterSet's whitespaceAndNewlineCharacterSet()
    set tagMatches to tagExpression's matchesInString:htmlText options:0 range:{0, htmlText's |length|()}
    repeat with tagMatch in tagMatches
        set tagText to htmlText's substringWithRange:(tagMatch's range())
        set prefixMatch to prefixExpression's firstMatchInString:tagText options:0 range:{0, tagText's |length|()}
        if prefixMatch is missing value then return "Unsupported declaration or malformed HTML tag."
        set tagName to ((tagText's substringWithRange:(prefixMatch's rangeAtIndex:2))'s lowercaseString()) as text
        if tagName is not in allowedTags then return "Unsupported HTML element: " & tagName & "."
        set nativeMatch to nativeExpression's firstMatchInString:tagText options:0 range:{0, tagText's |length|()}
        if nativeMatch is not missing value then return "Native checklist, attachment, or Apple-specific state was detected."
        set prefixRange to prefixMatch's range()
        set tailStart to prefixRange's |length|
        set tagTail to tagText's substringWithRange:{tailStart, (tagText's |length|()) - tailStart - 1}
        set tagTail to tagTail's stringByTrimmingCharactersInSet:whitespaceSet
        if (tagTail's hasSuffix:"/") as boolean then set tagTail to (tagTail's substringToIndex:((tagTail's |length|()) - 1))'s stringByTrimmingCharactersInSet:whitespaceSet
        set isClosing to ((tagText's substringWithRange:(prefixMatch's rangeAtIndex:1)) as text) is "/"
        if isClosing and (tagTail's |length|()) > 0 then return "Malformed closing HTML tag."
        repeat while (tagTail's |length|()) > 0
            set attributeMatch to attributeExpression's firstMatchInString:tagTail options:0 range:{0, tagTail's |length|()}
            if attributeMatch is missing value then return "Unsupported or malformed HTML attributes."
            set attributeName to ((tagTail's substringWithRange:(attributeMatch's rangeAtIndex:1))'s lowercaseString()) as text
            if attributeName is not in allowedAttributes then return "Unsupported HTML attribute: " & attributeName & "."
            set attributeValue to tagTail's substringWithRange:(attributeMatch's rangeAtIndex:2)
            set attributeValue to attributeValue's substringWithRange:{1, (attributeValue's |length|()) - 2}
            if attributeName is "type" and ((attributeValue's lowercaseString()) as text) is "checkbox" then return "Native checklist state was detected."
            if attributeName is "style" then
                set styleDeclarations to attributeValue's componentsSeparatedByString:";"
                repeat with styleDeclaration in styleDeclarations
                    set declarationText to styleDeclaration's stringByTrimmingCharactersInSet:whitespaceSet
                    if (declarationText's |length|()) > 0 then
                        set colonRange to declarationText's rangeOfString:":"
                        if (colonRange's |location|) is (current application's NSNotFound) then return "Malformed inline CSS."
                        set propertyName to (((declarationText's substringToIndex:(colonRange's |location|))'s stringByTrimmingCharactersInSet:whitespaceSet)'s lowercaseString()) as text
                        if propertyName is not in allowedStyles then return "Unsupported inline CSS property: " & propertyName & "."
                        set styleValue to ((declarationText's substringFromIndex:((colonRange's |location|) + 1))'s stringByTrimmingCharactersInSet:whitespaceSet)'s lowercaseString()
                        if ((styleValue's containsString:"url(") as boolean) or ((styleValue's containsString:"var(") as boolean) or ((styleValue's containsString:"expression(") as boolean) or ((styleValue's containsString:"attr(") as boolean) then return "Unsupported dynamic or media inline CSS."
                        if propertyName is "list-style" or propertyName is "list-style-type" then
                            if (styleValue as text) is not in allowedListStyles then return "Unsupported list styling may contain native checklist state."
                        end if
                    end if
                end repeat
            end if
            set attributeRange to attributeMatch's range()
            set tagTail to (tagTail's substringFromIndex:(attributeRange's |length|))'s stringByTrimmingCharactersInSet:whitespaceSet
        end repeat
    end repeat
    set remainingText to tagExpression's stringByReplacingMatchesInString:htmlText options:0 range:{0, htmlText's |length|()} withTemplate:""
    if (remainingText's containsString:"<") as boolean then return "Malformed HTML markup was detected."
    return missing value
end basicHTMLViolation

on requireExpectedModification(noteRef, requestData)
    set expectedValue to my optionalText(requestData, "expected_modified")
    if expectedValue is missing value then return
    tell application "Notes" to set modifiedDate to modification date of noteRef
    if my isoDate(modifiedDate) is not expectedValue then my failWith("CONFLICT", "The note changed since expected_modified. Read the note again before editing.")
end requireExpectedModification

on titleHTML(noteTitle)
    return "<h1>" & my escapeHTML(noteTitle) & "</h1>\n"
end titleHTML

on escapeHTML(inputValue)
    set outputText to NSString's stringWithString:inputValue
    set outputText to outputText's stringByReplacingOccurrencesOfString:"&" withString:"&amp;"
    set outputText to outputText's stringByReplacingOccurrencesOfString:"<" withString:"&lt;"
    set outputText to outputText's stringByReplacingOccurrencesOfString:">" withString:"&gt;"
    set outputText to outputText's stringByReplacingOccurrencesOfString:"\"" withString:"&quot;"
    return outputText as text
end escapeHTML

on bodyInner(existingHTML)
    set htmlText to NSString's stringWithString:("" & existingHTML)
    set lowerText to htmlText's lowercaseString()
    set openRange to lowerText's rangeOfString:"<body"
    set closeRange to lowerText's rangeOfString:"</body>" options:4
    if (openRange's |location|) is (current application's NSNotFound) or (closeRange's |location|) is (current application's NSNotFound) then return "" & existingHTML
    set openLocation to openRange's |location|
    set remaining to (lowerText's |length|()) - openLocation
    set tagEnd to lowerText's rangeOfString:">" options:0 range:{openLocation, remaining}
    if (tagEnd's |location|) is (current application's NSNotFound) then return "" & existingHTML
    set innerStart to (tagEnd's |location|) + 1
    set innerLength to (closeRange's |location|) - innerStart
    if innerLength is less than 0 then return "" & existingHTML
    return "" & (htmlText's substringWithRange:{innerStart, innerLength} as text)
end bodyInner

on appendHTML(existingHTML, fragmentHTML)
    -- Coerce before the text crosses back to Notes. An NSString makes set body
    -- fail with -1700. Insert the fragment inside the document Notes returned;
    -- a bare inner fragment makes the same setter fail with -10000.
    set htmlText to NSString's stringWithString:("" & existingHTML)
    -- 5 is NSBackwardsSearch (4) plus NSCaseInsensitiveSearch (1). Adding the
    -- constants themselves fails with -1700 in this AppleScriptObjC runtime.
    set closeRange to htmlText's rangeOfString:"</body>" options:5
    if (closeRange's |location|) is not (current application's NSNotFound) then
        set htmlText to htmlText's stringByReplacingCharactersInRange:{closeRange's |location|, 0} withString:("\n" & fragmentHTML)
    else
        set htmlText to (htmlText as text) & "\n" & (fragmentHTML as text)
    end if
    return "" & (htmlText as text)
end appendHTML

on containsText(haystackText, needleText)
    set stringValue to NSString's stringWithString:haystackText
    return (stringValue's localizedCaseInsensitiveContainsString:needleText) as boolean
end containsText

on isoDate(dateValue)
    set formatter to current application's NSDateFormatter's new()
    formatter's setLocale:(current application's NSLocale's localeWithLocaleIdentifier:"en_US_POSIX")
    formatter's setTimeZone:(current application's NSTimeZone's timeZoneForSecondsFromGMT:0)
    formatter's setDateFormat:"yyyy-MM-dd'T'HH:mm:ss'Z'"
    return (formatter's stringFromDate:dateValue) as text
end isoDate

on collectionResult(collectionName, objectArray)
    set outputData to NSMutableDictionary's dictionary()
    outputData's setObject:objectArray forKey:collectionName
    return outputData
end collectionResult

on optionalText(requestData, fieldName)
    set fieldValue to requestData's objectForKey:fieldName
    if fieldValue is missing value then return missing value
    if fieldValue is NSNull's |null|() then return missing value
    if not (fieldValue's isKindOfClass:NSString) as boolean then my failWith("INVALID_ARGUMENT", fieldName & " must be text.")
    return fieldValue as text
end optionalText

on requiredText(requestData, fieldName)
    set fieldValue to my optionalText(requestData, fieldName)
    if fieldValue is missing value or fieldValue is "" then my failWith("INVALID_ARGUMENT", fieldName & " must be nonempty text.")
    return fieldValue
end requiredText

on optionalBoolean(requestData, fieldName, defaultValue)
    set fieldValue to requestData's objectForKey:fieldName
    if fieldValue is missing value then return defaultValue
    return fieldValue as boolean
end optionalBoolean

on jsonText(objectValue)
    set {jsonData, jsonError} to NSJSONSerialization's dataWithJSONObject:objectValue options:0 |error|:(reference)
    if jsonData is missing value then error "JSON serialization failed." number -30002
    return (NSString's alloc()'s initWithData:jsonData encoding:(current application's NSUTF8StringEncoding)) as text
end jsonText

on failWith(errorCode, errorMessage)
    error (errorCode & ": " & errorMessage) number -30001
end failWith
