-- Static AppleScriptObjC bridge. JSON is stdin data, never interpolated into code.
-- Compile only: osacompile -o /tmp/mail.scpt scripts/mail.applescript
-- The only Mail send command in this file is the one line in sendMessage.
-- There is no delete command. Trash is the account's trash mailbox, compared as a Mail object.
-- An argv payload is rejected so message text cannot land on the process list.
use framework "Foundation"
use scripting additions

property NSString : a reference to current application's NSString
property NSMutableDictionary : a reference to current application's NSMutableDictionary
property NSMutableArray : a reference to current application's NSMutableArray
property NSJSONSerialization : a reference to current application's NSJSONSerialization
property NSNull : a reference to current application's NSNull
property maxMessagesExamined : 2000
property maxContentCharacters : 100000

on run argv
    try
        if (count argv) is not 0 then my failWith("INVALID_ARGUMENT", "Mail requests must be JSON on stdin.")
        set inputData to current application's NSFileHandle's fileHandleWithStandardInput()'s readDataToEndOfFile()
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
        set errorCode to "MAIL_ERROR"
        if errorNumber is -1743 then set errorCode to "AUTOMATION_DENIED"
        if errorNumber is -1712 then set errorCode to "TIMEOUT"
        if errorNumber is -600 then set errorCode to "APP_UNAVAILABLE"
        if errorNumber is -30001 then
            set delimiterIndex to offset of ": " in errorMessage
            if delimiterIndex > 0 then
                set errorCode to text 1 thru (delimiterIndex - 1) of errorMessage
                set errorMessage to text (delimiterIndex + 2) thru -1 of errorMessage
            end if
        else
            set errorMessage to "Mail returned an AppleEvent error."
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
    if operationName is "mail_list_accounts" then return my listAccounts()
    if operationName is "mail_list_mailboxes" then return my listMailboxes(requestData)
    if operationName is "mail_list_messages" then return my listMessages(requestData)
    if operationName is "mail_get_message" then return my getMessage(requestData)
    if operationName is "mail_move_message" then return my moveMessage(requestData)
    if operationName is "mail_create_draft" then return my createDraft(requestData)
    if operationName is "mail_send_message" then return my sendMessage(requestData)
    if operationName is "mail_delete_message" then return my deleteMessage(requestData)
    my failWith("UNKNOWN_OPERATION", "Unknown Mail operation: " & operationName)
end dispatchRequest

on listAccounts()
    set outputData to NSMutableArray's array()
    tell application "Mail" to set accountRefs to every account
    repeat with accountRef in accountRefs
        set entryData to NSMutableDictionary's dictionary()
        tell application "Mail"
            set accountName to name of accountRef
            set isEnabled to enabled of accountRef
            set addresses to email addresses of accountRef
        end tell
        entryData's setObject:(my accountIdentifier(accountName)) forKey:"id"
        entryData's setObject:accountName forKey:"name"
        entryData's setObject:isEnabled forKey:"enabled"
        entryData's setObject:(my textArray(addresses)) forKey:"email_addresses"
        outputData's addObject:entryData
    end repeat
    return my collectionResult("accounts", outputData)
end listAccounts

on listMailboxes(requestData)
    set outputData to NSMutableArray's array()
    set requestedAccount to my optionalText(requestData, "account_id")
    if requestedAccount is missing value then
        tell application "Mail" to set accountRefs to every account
    else
        set accountRefs to {my findAccount(my accountNameFromIdentifier(requestedAccount))}
    end if
    repeat with accountRef in accountRefs
        tell application "Mail" to set accountName to name of accountRef
        set trashRef to my trashMailbox(accountRef)
        tell application "Mail" to set childRefs to every mailbox of accountRef
        repeat with childRef in childRefs
            my collectMailbox(childRef, accountName, {}, outputData, trashRef)
        end repeat
    end repeat
    return my collectionResult("mailboxes", outputData)
end listMailboxes

on collectMailbox(mailboxRef, accountName, parentNames, outputData, trashRef)
    tell application "Mail" to set boxName to name of mailboxRef
    set pathNames to parentNames & {boxName}
    set entryData to NSMutableDictionary's dictionary()
    tell application "Mail" to set unreadValue to unread count of mailboxRef
    set isTrash to false
    set trashKnown to trashRef is not missing value
    if trashKnown then
        set matched to my mailboxesMatch(mailboxRef, trashRef)
        if matched is missing value then
            set trashKnown to false
        else
            set isTrash to matched
        end if
    end if
    entryData's setObject:(my mailboxIdentifier(accountName, pathNames)) forKey:"id"
    entryData's setObject:(my accountIdentifier(accountName)) forKey:"account_id"
    entryData's setObject:accountName forKey:"account_name"
    entryData's setObject:boxName forKey:"name"
    entryData's setObject:unreadValue forKey:"unread_count"
    entryData's setObject:isTrash forKey:"is_trash"
    entryData's setObject:trashKnown forKey:"trash_identified"
    outputData's addObject:entryData
    tell application "Mail" to set childRefs to every mailbox of mailboxRef
    repeat with childRef in childRefs
        my collectMailbox(childRef, accountName, pathNames, outputData, trashRef)
    end repeat
end collectMailbox

on listMessages(requestData)
    set mailboxID to my requiredText(requestData, "mailbox_id")
    set parsed to my parseMailbox(mailboxID)
    set accountName to item 1 of parsed
    set pathNames to item 2 of parsed
    set mailboxRef to my resolveMailbox(accountName, pathNames)
    set queryText to my optionalText(requestData, "query")
    set unreadOnly to my optionalBoolean(requestData, "unread_only", false)
    set includeBody to my optionalBoolean(requestData, "include_body", false)
    set limitValue to my optionalInteger(requestData, "limit", 25)
    set offsetValue to my optionalInteger(requestData, "offset", 0)
    set resumeValue to my optionalInteger(requestData, "resume_examined", 0)
    if limitValue < 1 or limitValue > 100 then my failWith("INVALID_ARGUMENT", "limit must be an integer from 1 to 100.")
    if offsetValue < 0 or offsetValue > 100000 then my failWith("INVALID_ARGUMENT", "offset must be an integer from 0 to 100000.")
    if resumeValue < 0 or resumeValue > 100000000 then my failWith("INVALID_ARGUMENT", "resume_examined must be an integer from 0 to 100000000.")
    if queryText is not missing value and (length of queryText) > 200 then my failWith("INVALID_ARGUMENT", "query must be at most 200 characters.")
    tell application "Mail" to set messageRefs to messages of mailboxRef
    set outputData to NSMutableArray's array()
    set examined to 0
    set matched to 0
    set hasMore to false
    set scanLimited to false
    set finished to true
    set skipped to 0
    -- Skip resume_examined messages, then apply maxMessagesExamined. Keep this
    -- walk aligned with scanMailMessages in MailAdapter.swift.
    repeat with messageRef in messageRefs
        if skipped < resumeValue then
            set skipped to skipped + 1
        else
            if examined is greater than or equal to maxMessagesExamined then
                set scanLimited to true
                set finished to false
                exit repeat
            end if
            set examined to examined + 1
            tell application "Mail"
                set subjectText to subject of messageRef
                set senderText to sender of messageRef
                set isRead to read status of messageRef
            end tell
            if my messageMatches(subjectText, senderText, isRead, queryText, unreadOnly) then
                set matched to matched + 1
                if matched > offsetValue then
                    if (outputData's |count|()) as integer < limitValue then
                        outputData's addObject:(my messageSummary(messageRef, accountName, pathNames, mailboxID, includeBody))
                    else
                        set hasMore to true
                        set finished to false
                        exit repeat
                    end if
                end if
            end if
        end if
    end repeat
    set resultData to NSMutableDictionary's dictionary()
    resultData's setObject:outputData forKey:"messages"
    resultData's setObject:mailboxID forKey:"mailbox_id"
    resultData's setObject:offsetValue forKey:"offset"
    resultData's setObject:limitValue forKey:"limit"
    resultData's setObject:scanLimited forKey:"scan_limited"
    resultData's setObject:examined forKey:"examined"
    if scanLimited then resultData's setObject:(resumeValue + examined) forKey:"resume_examined"
    resultData's setObject:"mailbox_order" forKey:"sort"
    if finished then
        resultData's setObject:matched forKey:"match_count"
        resultData's setObject:hasMore forKey:"has_more"
    else
        resultData's setObject:(NSNull's |null|()) forKey:"match_count"
        if scanLimited then
            resultData's setObject:(NSNull's |null|()) forKey:"has_more"
        else
            resultData's setObject:hasMore forKey:"has_more"
        end if
    end if
    return resultData
end listMessages

on getMessage(requestData)
    set found to my findMessage(my requiredText(requestData, "message_id"))
    set messageRef to item 1 of found
    set accountName to item 2 of found
    set pathNames to item 3 of found
    set mailboxID to my mailboxIdentifier(accountName, pathNames)
    return my messageDetail(messageRef, accountName, pathNames, mailboxID)
end getMessage

on trashMailbox(accountRef)
    try
        tell application "Mail" to set trashRef to trash mailbox of accountRef
        if trashRef is missing value then return missing value
        return trashRef
    on error
        return missing value
    end try
end trashMailbox

on mailboxesMatch(leftRef, rightRef)
    try
        tell application "Mail" to set sameBox to (leftRef is rightRef)
        return sameBox
    on error
        return missing value
    end try
end mailboxesMatch

on requireSameMailbox(leftRef, rightRef)
    set matched to my mailboxesMatch(leftRef, rightRef)
    if matched is missing value then my failWith("UNSUPPORTED_OPERATION", "Mail could not compare a mailbox with Trash, so the message was left where it is.")
    return matched
end requireSameMailbox

on serverMode(requestData)
    set modeText to my optionalText(requestData, "pome_mode")
    if modeText is missing value then return ""
    return modeText
end serverMode

on mailboxOfMessage(messageRef)
    tell application "Mail" to set boxRef to mailbox of messageRef
    return boxRef
end mailboxOfMessage

on moveMessage(requestData)
    set messageID to my requiredText(requestData, "message_id")
    set destinationID to my requiredText(requestData, "mailbox_id")
    set modeText to my serverMode(requestData)
    set found to my findMessage(messageID)
    set messageRef to item 1 of found
    set parsedDest to my parseMailbox(destinationID)
    set destAccount to item 1 of parsedDest
    set destPath to item 2 of parsedDest
    set destRef to my resolveMailbox(destAccount, destPath)
    set destAccountRef to my findAccount(destAccount)
    set trashRef to my trashMailbox(destAccountRef)
    if trashRef is missing value then
        if modeText is not "full" then my failWith("UNSUPPORTED_OPERATION", "Mail did not identify a Trash mailbox, so this move was refused. The message was not moved.")
    else
        set destinationIsTrash to my requireSameMailbox(destRef, trashRef)
        if destinationIsTrash and modeText is not "full" then my failWith("UNSUPPORTED_OPERATION", "Moving a message to Trash requires full mode. The message was not moved.")
    end if
    tell application "Mail" to set mailbox of messageRef to destRef
    tell application "Mail"
        set newNumeric to id of messageRef
        set newBoxName to name of mailbox of messageRef
    end tell
    set leafName to item -1 of destPath
    if (newBoxName as text) is not (leafName as text) then my failWith("MAIL_ERROR", "Mail did not report the message in the destination mailbox.")
    set newID to my messageIdentifier(destAccount, destPath, newNumeric as text)
    set resultData to NSMutableDictionary's dictionary()
    resultData's setObject:true forKey:"moved"
    resultData's setObject:false forKey:"sent"
    resultData's setObject:newID forKey:"message_id"
    resultData's setObject:destinationID forKey:"mailbox_id"
    return resultData
end moveMessage

on createDraft(requestData)
    set messageRef to my prepareOutgoing(requestData, false)
    tell application "Mail" to set visible of messageRef to false
    set resultData to my composeEcho(requestData)
    resultData's setObject:false forKey:"sent"
    resultData's setObject:false forKey:"accepted"
    resultData's setObject:false forKey:"remote_delivery_confirmed"
    resultData's setObject:(NSNull's |null|()) forKey:"message_id"
    return resultData
end createDraft

on sendMessage(requestData)
    set messageRef to my prepareOutgoing(requestData, true)
    tell application "Mail" to set accepted to send messageRef
    if accepted is not true then my failWith("MAIL_ERROR", "Mail did not accept the message.")
    set resultData to my composeEcho(requestData)
    resultData's setObject:true forKey:"sent"
    resultData's setObject:true forKey:"accepted"
    resultData's setObject:false forKey:"remote_delivery_confirmed"
    resultData's setObject:(NSNull's |null|()) forKey:"message_id"
    return resultData
end sendMessage

on deleteMessage(requestData)
    set messageID to my requiredText(requestData, "message_id")
    set found to my findMessage(messageID)
    set messageRef to item 1 of found
    set mailboxRef to item 4 of found
    set accountRef to missing value
    try
        tell application "Mail" to set accountRef to account of mailboxRef
    on error
        my failWith("UNSUPPORTED_OPERATION", "Mail did not identify the account for this message, so it was not moved to Trash.")
    end try
    if accountRef is missing value then my failWith("UNSUPPORTED_OPERATION", "Mail did not identify the account for this message, so it was not moved to Trash.")
    set trashRef to my trashMailbox(accountRef)
    if trashRef is missing value then my failWith("UNSUPPORTED_OPERATION", "Mail did not identify a Trash mailbox for this account, so the message was not moved.")
    if my requireSameMailbox(mailboxRef, trashRef) then my failWith("UNSUPPORTED_OPERATION", "Pome does not permanently delete mail that is already in Trash.")
    tell application "Mail" to set mailbox of messageRef to trashRef
    set landed to my mailboxesMatch(my mailboxOfMessage(messageRef), trashRef)
    if landed is not true then my failWith("MAIL_ERROR", "Mail did not report the message in Trash. Inspect the mailbox before retrying.")
    set resultData to NSMutableDictionary's dictionary()
    resultData's setObject:true forKey:"deleted"
    resultData's setObject:true forKey:"trashed"
    resultData's setObject:false forKey:"permanent"
    resultData's setObject:false forKey:"sent"
    resultData's setObject:messageID forKey:"message_id"
    return resultData
end deleteMessage

on prepareOutgoing(requestData, requireRecipient)
    set subjectText to my optionalText(requestData, "subject")
    if subjectText is missing value then set subjectText to ""
    set bodyText to my optionalText(requestData, "body")
    if bodyText is missing value then set bodyText to ""
    if subjectText is "" and bodyText is "" then my failWith("INVALID_ARGUMENT", "subject or body is required.")
    if (length of subjectText) > 998 then my failWith("INVALID_ARGUMENT", "subject must be at most 998 characters.")
    if (length of bodyText) > maxContentCharacters then my failWith("INVALID_ARGUMENT", "body must be at most 100000 characters.")
    if subjectText contains linefeed or subjectText contains return then my failWith("INVALID_ARGUMENT", "subject must fit on one line.")
    set toList to my addressList(requestData, "to")
    set ccList to my addressList(requestData, "cc")
    set bccList to my addressList(requestData, "bcc")
    if requireRecipient and (count of toList) is 0 then my failWith("INVALID_ARGUMENT", "Sending mail requires at least one to address.")
    set fromText to my optionalText(requestData, "from")
    if fromText is not missing value then
        if not my senderIsConfigured(fromText) then my failWith("INVALID_ARGUMENT", "from must be an email address of an enabled Mail account.")
    end if
    tell application "Mail"
        set messageRef to make new outgoing message with properties {subject:subjectText, content:bodyText, visible:false}
    end tell
    my addRecipients(messageRef, "to", toList)
    my addRecipients(messageRef, "cc", ccList)
    my addRecipients(messageRef, "bcc", bccList)
    if fromText is not missing value then
        tell application "Mail" to set sender of messageRef to fromText
    end if
    return messageRef
end prepareOutgoing

on addRecipients(messageRef, kindName, addresses)
    repeat with addressRef in addresses
        set addressText to addressRef as text
        tell application "Mail"
            if kindName is "to" then
                make new to recipient at end of to recipients of messageRef with properties {address:addressText}
            else if kindName is "cc" then
                make new cc recipient at end of cc recipients of messageRef with properties {address:addressText}
            else if kindName is "bcc" then
                make new bcc recipient at end of bcc recipients of messageRef with properties {address:addressText}
            end if
        end tell
    end repeat
end addRecipients

on senderIsConfigured(fromText)
    tell application "Mail" to set accountRefs to every account
    repeat with accountRef in accountRefs
        tell application "Mail"
            set isEnabled to enabled of accountRef
            set addresses to email addresses of accountRef
        end tell
        if isEnabled then
            repeat with addressRef in addresses
                if my sameAddress(addressRef as text, fromText) then return true
            end repeat
        end if
    end repeat
    return false
end senderIsConfigured

on findAccount(accountName)
    tell application "Mail" to set matches to every account whose name is accountName
    if (count of matches) is not 1 then my failWith("NOT_FOUND", "Mail account name did not match exactly one account.")
    return item 1 of matches
end findAccount

on resolveMailbox(accountName, pathNames)
    set accountRef to my findAccount(accountName)
    set currentRef to accountRef
    set depth to 0
    repeat with pathRef in pathNames
        set depth to depth + 1
        set wanted to pathRef as text
        if depth is 1 then
            tell application "Mail" to set children to every mailbox of accountRef
        else
            tell application "Mail" to set children to every mailbox of currentRef
        end if
        set foundRef to missing value
        set matchCount to 0
        repeat with childRef in children
            tell application "Mail" to set childName to name of childRef
            if childName is wanted then
                set matchCount to matchCount + 1
                set foundRef to childRef
            end if
        end repeat
        if matchCount is 0 then my failWith("NOT_FOUND", "Mailbox was not found.")
        if matchCount is greater than 1 then my failWith("NOT_FOUND", "Mailbox name matched more than one mailbox.")
        set currentRef to foundRef
    end repeat
    return currentRef
end resolveMailbox

on findMessage(messageID)
    set parsed to my parseMessage(messageID)
    set accountName to item 1 of parsed
    set pathNames to item 2 of parsed
    set numericText to item 3 of parsed
    set mailboxRef to my resolveMailbox(accountName, pathNames)
    set numericID to numericText as integer
    tell application "Mail" to set matches to messages of mailboxRef whose id is numericID
    if (count of matches) is 0 then my failWith("NOT_FOUND", "Message was not found.")
    if (count of matches) is greater than 1 then my failWith("NOT_FOUND", "Message id matched more than one message.")
    return {item 1 of matches, accountName, pathNames, mailboxRef}
end findMessage

on messageMatches(subjectText, senderText, isRead, queryText, unreadOnly)
    if unreadOnly and isRead then return false
    if queryText is missing value or queryText is "" then return true
    if my containsText(subjectText as text, queryText) then return true
    if my containsText(senderText as text, queryText) then return true
    return false
end messageMatches

on messageSummary(messageRef, accountName, pathNames, mailboxID, includeBody)
    set entryData to NSMutableDictionary's dictionary()
    tell application "Mail"
        set numericID to id of messageRef
        set subjectText to subject of messageRef
        set senderText to sender of messageRef
        set receivedDate to date received of messageRef
        set sentDate to date sent of messageRef
        set isRead to read status of messageRef
        set isFlagged to flagged status of messageRef
        set headerID to message id of messageRef
    end tell
    entryData's setObject:(my messageIdentifier(accountName, pathNames, numericID as text)) forKey:"id"
    entryData's setObject:mailboxID forKey:"mailbox_id"
    if subjectText is missing value then set subjectText to ""
    if senderText is missing value then set senderText to ""
    entryData's setObject:(subjectText as text) forKey:"subject"
    entryData's setObject:(senderText as text) forKey:"sender"
    entryData's setObject:(my isoOrNull(receivedDate)) forKey:"date_received"
    entryData's setObject:(my isoOrNull(sentDate)) forKey:"date_sent"
    entryData's setObject:isRead forKey:"read"
    entryData's setObject:isFlagged forKey:"flagged"
    if headerID is missing value then
        entryData's setObject:(NSNull's |null|()) forKey:"rfc822_message_id"
    else
        entryData's setObject:(headerID as text) forKey:"rfc822_message_id"
    end if
    if includeBody then my addContent(entryData, messageRef, isRead)
    return entryData
end messageSummary

on messageDetail(messageRef, accountName, pathNames, mailboxID)
    set entryData to my messageSummary(messageRef, accountName, pathNames, mailboxID, true)
    tell application "Mail"
        set sizeValue to message size of messageRef
        set toRefs to every to recipient of messageRef
        set ccRefs to every cc recipient of messageRef
        set bccRefs to every bcc recipient of messageRef
        set attachmentRefs to every mail attachment of messageRef
    end tell
    entryData's setObject:sizeValue forKey:"message_size"
    entryData's setObject:(my recipientArray(toRefs)) forKey:"to"
    entryData's setObject:(my recipientArray(ccRefs)) forKey:"cc"
    entryData's setObject:(my recipientArray(bccRefs)) forKey:"bcc"
    entryData's setObject:(my attachmentArray(attachmentRefs)) forKey:"attachments"
    return entryData
end messageDetail

on addContent(entryData, messageRef, wasRead)
    set bodyText to ""
    try
        tell application "Mail" to set bodyText to content of messageRef as text
    on error errorMessage number errorNumber
        my restoreUnread(messageRef, wasRead)
        error errorMessage number errorNumber
    end try
    set restored to my restoreUnread(messageRef, wasRead)
    set truncated to false
    if (length of bodyText) > maxContentCharacters then
        set bodyText to text 1 thru maxContentCharacters of bodyText
        set truncated to true
    end if
    entryData's setObject:bodyText forKey:"content"
    entryData's setObject:truncated forKey:"content_truncated"
    entryData's setObject:restored forKey:"read_status_restored"
end addContent

on restoreUnread(messageRef, wasRead)
    if wasRead is not false then return true
    try
        tell application "Mail" to set read status of messageRef to false
    on error
        return false
    end try
    try
        tell application "Mail" to set nowRead to read status of messageRef
        if nowRead is false then return true
        return false
    on error
        return false
    end try
end restoreUnread

on recipientArray(recipientRefs)
    set outputData to NSMutableArray's array()
    repeat with recipientRef in recipientRefs
        set entryData to NSMutableDictionary's dictionary()
        tell application "Mail"
            set personName to name of recipientRef
            set addressText to address of recipientRef
        end tell
        if personName is missing value then
            entryData's setObject:(NSNull's |null|()) forKey:"name"
        else
            entryData's setObject:(personName as text) forKey:"name"
        end if
        entryData's setObject:(addressText as text) forKey:"address"
        outputData's addObject:entryData
    end repeat
    return outputData
end recipientArray

on attachmentArray(attachmentRefs)
    set outputData to NSMutableArray's array()
    repeat with attachmentRef in attachmentRefs
        set entryData to NSMutableDictionary's dictionary()
        tell application "Mail"
            set attachmentName to name of attachmentRef
            set attachmentType to MIME type of attachmentRef
            set attachmentSize to file size of attachmentRef
            set isDownloaded to downloaded of attachmentRef
        end tell
        if attachmentName is missing value then set attachmentName to ""
        entryData's setObject:(attachmentName as text) forKey:"name"
        if attachmentType is missing value then
            entryData's setObject:(NSNull's |null|()) forKey:"mime_type"
        else
            entryData's setObject:(attachmentType as text) forKey:"mime_type"
        end if
        if attachmentSize is missing value then set attachmentSize to 0
        entryData's setObject:attachmentSize forKey:"file_size"
        entryData's setObject:isDownloaded forKey:"downloaded"
        outputData's addObject:entryData
    end repeat
    return outputData
end attachmentArray

on composeEcho(requestData)
    set resultData to NSMutableDictionary's dictionary()
    set subjectText to my optionalText(requestData, "subject")
    if subjectText is missing value then set subjectText to ""
    resultData's setObject:subjectText forKey:"subject"
    my setAddressList(resultData, "to", my addressList(requestData, "to"))
    my setAddressList(resultData, "cc", my addressList(requestData, "cc"))
    my setAddressList(resultData, "bcc", my addressList(requestData, "bcc"))
    set fromText to my optionalText(requestData, "from")
    if fromText is missing value then
        resultData's setObject:(NSNull's |null|()) forKey:"from"
    else
        resultData's setObject:fromText forKey:"from"
    end if
    return resultData
end composeEcho

on setAddressList(resultData, keyName, addresses)
    set outputData to NSMutableArray's array()
    repeat with addressRef in addresses
        outputData's addObject:(addressRef as text)
    end repeat
    resultData's setObject:outputData forKey:keyName
end setAddressList

on accountIdentifier(accountName)
    return "a~" & my encodeText(accountName as text)
end accountIdentifier

on accountNameFromIdentifier(identifier)
    set parts to my splitText(identifier, "~")
    if (count of parts) is not 2 then my failWith("INVALID_ARGUMENT", "account_id is invalid.")
    if item 1 of parts is not "a" then my failWith("INVALID_ARGUMENT", "account_id is invalid.")
    return my decodeText(item 2 of parts)
end accountNameFromIdentifier

on mailboxIdentifier(accountName, pathNames)
    set identifier to "b~" & my encodeText(accountName as text)
    repeat with pathRef in pathNames
        set identifier to identifier & "~" & my encodeText(pathRef as text)
    end repeat
    return identifier
end mailboxIdentifier

on messageIdentifier(accountName, pathNames, numericText)
    set identifier to "m~" & my encodeText(accountName as text)
    repeat with pathRef in pathNames
        set identifier to identifier & "~" & my encodeText(pathRef as text)
    end repeat
    return identifier & "~" & numericText
end messageIdentifier

on parseMailbox(identifier)
    set parts to my splitText(identifier, "~")
    if (count of parts) < 3 then my failWith("INVALID_ARGUMENT", "mailbox_id is invalid.")
    if item 1 of parts is not "b" then my failWith("INVALID_ARGUMENT", "mailbox_id is invalid.")
    set accountName to my decodeText(item 2 of parts)
    set pathNames to {}
    repeat with indexValue from 3 to (count of parts)
        set end of pathNames to my decodeText(item indexValue of parts)
    end repeat
    return {accountName, pathNames}
end parseMailbox

on parseMessage(identifier)
    set parts to my splitText(identifier, "~")
    if (count of parts) < 4 then my failWith("INVALID_ARGUMENT", "message_id is invalid.")
    if item 1 of parts is not "m" then my failWith("INVALID_ARGUMENT", "message_id is invalid.")
    set numericText to item -1 of parts
    if not my isDigits(numericText) then my failWith("INVALID_ARGUMENT", "message_id is invalid.")
    set accountName to my decodeText(item 2 of parts)
    set pathNames to {}
    repeat with indexValue from 3 to ((count of parts) - 1)
        set end of pathNames to my decodeText(item indexValue of parts)
    end repeat
    if (count of pathNames) is 0 then my failWith("INVALID_ARGUMENT", "message_id is invalid.")
    return {accountName, pathNames, numericText}
end parseMessage

on encodeText(sourceText)
    set textValue to NSString's stringWithString:sourceText
    set rawData to textValue's dataUsingEncoding:(current application's NSUTF8StringEncoding)
    set encoded to rawData's base64EncodedStringWithOptions:0
    set encodedText to encoded as text
    set encodedText to my replaceText(encodedText, "+", "-")
    set encodedText to my replaceText(encodedText, "/", "_")
    set encodedText to my replaceText(encodedText, "=", "")
    return encodedText
end encodeText

on decodeText(encodedText)
    set padded to encodedText as text
    set padded to my replaceText(padded, "-", "+")
    set padded to my replaceText(padded, "_", "/")
    set remainder to (length of padded) mod 4
    if remainder is 1 then my failWith("INVALID_ARGUMENT", "Identifier encoding is invalid.")
    if remainder is 2 then set padded to padded & "=="
    if remainder is 3 then set padded to padded & "="
    set decodedData to current application's NSData's alloc()'s initWithBase64EncodedString:padded options:0
    if decodedData is missing value then my failWith("INVALID_ARGUMENT", "Identifier encoding is invalid.")
    set decoded to current application's NSString's alloc()'s initWithData:decodedData encoding:(current application's NSUTF8StringEncoding)
    if decoded is missing value then my failWith("INVALID_ARGUMENT", "Identifier encoding is invalid.")
    return decoded as text
end decodeText

on isDigits(sourceText)
    if sourceText is "" then return false
    set digits to current application's NSCharacterSet's decimalDigitCharacterSet()
    set textValue to NSString's stringWithString:sourceText
    set trimmed to textValue's stringByTrimmingCharactersInSet:digits
    return ((trimmed's |length|()) as integer) is 0
end isDigits

on textArray(values)
    set outputData to NSMutableArray's array()
    repeat with valueRef in values
        outputData's addObject:(valueRef as text)
    end repeat
    return outputData
end textArray

on sameAddress(leftText, rightText)
    set leftValue to NSString's stringWithString:leftText
    set comparison to leftValue's caseInsensitiveCompare:rightText
    return comparison is (current application's NSOrderedSame)
end sameAddress

on containsText(haystackText, needleText)
    set stringValue to NSString's stringWithString:haystackText
    return (stringValue's localizedCaseInsensitiveContainsString:needleText) as boolean
end containsText

on isoOrNull(dateValue)
    if dateValue is missing value then return NSNull's |null|()
    return my isoDate(dateValue)
end isoOrNull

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

on addressList(requestData, fieldName)
    set fieldValue to requestData's objectForKey:fieldName
    if fieldValue is missing value then return {}
    if fieldValue is NSNull's |null|() then return {}
    if not (fieldValue's isKindOfClass:(current application's NSArray)) as boolean then my failWith("INVALID_ARGUMENT", fieldName & " must be a list.")
    set total to (fieldValue's |count|()) as integer
    if total > 50 then my failWith("INVALID_ARGUMENT", fieldName & " has too many addresses.")
    set output to {}
    if total is 0 then return output
    repeat with indexValue from 0 to (total - 1)
        set entryValue to (fieldValue's objectAtIndex:indexValue)
        if not (entryValue's isKindOfClass:NSString) as boolean then my failWith("INVALID_ARGUMENT", fieldName & " entries must be text.")
        set addressText to entryValue as text
        if addressText is "" then my failWith("INVALID_ARGUMENT", fieldName & " entries must be nonempty.")
        if my addressIsUnsafe(addressText) then my failWith("INVALID_ARGUMENT", fieldName & " must be an email address.")
        set end of output to addressText
    end repeat
    return output
end addressList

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
    if fieldValue is true or fieldValue is false then return fieldValue as boolean
    my failWith("INVALID_ARGUMENT", fieldName & " must be a boolean.")
end optionalBoolean

on optionalInteger(requestData, fieldName, defaultValue)
    set fieldValue to requestData's objectForKey:fieldName
    if fieldValue is missing value then return defaultValue
    if fieldValue is true or fieldValue is false then my failWith("INVALID_ARGUMENT", fieldName & " must be an integer.")
    if not (fieldValue's isKindOfClass:(current application's NSNumber)) as boolean then my failWith("INVALID_ARGUMENT", fieldName & " must be an integer.")
    return fieldValue as integer
end optionalInteger

on addressIsUnsafe(addressText)
    if (length of addressText) < 3 or (length of addressText) > 320 then return true
    if addressText contains " " or addressText contains tab or addressText contains return or addressText contains linefeed then return true
    set quoteText to ASCII character 34
    if addressText contains "<" or addressText contains ">" or addressText contains quoteText or addressText contains "," then return true
    set atIndex to offset of "@" in addressText
    if atIndex < 2 then return true
    if atIndex is (length of addressText) then return true
    set domainText to text (atIndex + 1) thru -1 of addressText
    if domainText does not contain "." then return true
    if text 1 thru 1 of domainText is "." then return true
    if text -1 thru -1 of domainText is "." then return true
    return false
end addressIsUnsafe

on replaceText(sourceText, targetText, replacementText)
    set value to NSString's stringWithString:sourceText
    return (value's stringByReplacingOccurrencesOfString:targetText withString:replacementText) as text
end replaceText

on splitText(sourceText, separatorText)
    set value to NSString's stringWithString:sourceText
    set parts to value's componentsSeparatedByString:separatorText
    set output to {}
    set total to (parts's |count|()) as integer
    if total is 0 then return output
    repeat with indexValue from 0 to (total - 1)
        set end of output to ((parts's objectAtIndex:indexValue) as text)
    end repeat
    return output
end splitText

on jsonText(objectValue)
    set {jsonData, jsonError} to NSJSONSerialization's dataWithJSONObject:objectValue options:0 |error|:(reference)
    if jsonData is missing value then error "JSON serialization failed." number -30002
    return (NSString's alloc()'s initWithData:jsonData encoding:(current application's NSUTF8StringEncoding)) as text
end jsonText

on failWith(errorCode, errorMessage)
    error (errorCode & ": " & errorMessage) number -30001
end failWith
