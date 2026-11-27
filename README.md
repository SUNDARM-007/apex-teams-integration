# Send Messages to Microsoft Teams from Oracle APEX (Power Automate + PL/SQL)

**Author:** Sundar M, Oracle ACE Apprentice
**Date:** 27 November 2026
**Tags:** Oracle APEX, PL/SQL, Microsoft Teams, Power Automate, APEX_WEB_SERVICE

Email is not always where people look first. Many teams live in Microsoft Teams, so a message there gets seen sooner. This guide shows how an Oracle APEX application can send a **personal Teams message to one specific person**, identified by their work email, whenever something happens: a record is assigned, an approval is requested, a job fails, a new colleague joins.

You build three reusable pieces:

1. A **Power Automate flow** that receives a card through a webhook link and posts it to a person's Teams chat.
2. A **PL/SQL package** with simple procedures to send a message from anywhere in your APEX code.
3. A **call from your application**, here an example that sends a "Welcome onboard" message when a new employee is added in an Interactive Grid.

![A message sent from APEX, shown in Teams](images/08-teams-welcome-card.png)

---

## How it works

```
Any APEX code (page process, dynamic action, automation, trigger)
   -> TEAMS_NOTIFY_PKG.send_message(email, title, text, facts)
        builds an Adaptive Card whose first element is the hidden recipient email,
        wraps it in the Teams message envelope,
        POSTs it to the flow's webhook link
      -> Power Automate flow "Teams Individual Notification"
           posts the card to that person's Teams chat
```

The card carries its own recipient: the **first element of the card is a hidden text block that holds the person's email address**, and the flow takes the recipient from it. That keeps the flow generic. Any APEX code can send any card to any person without changing the flow.

## What you need

- Oracle APEX, and a workspace that can make outbound HTTPS calls.
- A Microsoft 365 work account with Teams and Power Automate.
- The recipient must be a **user in the same Microsoft 365 tenant**. Personal accounts such as `@outlook.com` are not part of a company tenant, so the flow cannot chat with them.

---

## Part 1: The Power Automate flow and the webhook link

### 1. Create the flow

In Power Automate, open **My flows → New flow → Instant cloud flow**.

![My flows, New flow, Instant cloud flow](images/01-power-automate-new-instant-flow.png)

Give the flow a name (mine is `Teams Individual Notification`). In the list of triggers, search for **webhook**, select **When a Teams webhook request is received**, and click **Create**.

![Name the flow and pick the Teams webhook trigger](images/02-power-automate-name-and-trigger.png)

In the trigger, set **Who can trigger the flow?** to **Anyone**. APEX is outside Teams and cannot sign in, so the secret webhook link is what protects the flow.

### 2. Add the Teams action

Add the action **Microsoft Teams → Post card in a chat or channel** and configure it:

| Field | Value |
|---|---|
| Post as | Flow bot |
| Post in | Chat with Flow bot |
| Recipient | an expression on `triggerBody()` that returns the email stored in the card |
| Adaptive Card | an expression on `triggerBody()` that returns the card |

The action is connected with your own work account (shown under **Connected to**). **Save** the flow with the button at the top.

![The Post card action](images/03-flow-post-card-action.png)

### 3. Copy the webhook link from Teams

In Teams, open the **Workflows** app. Under **Your workflows**, the new flow is listed as **Active**. Click it.

![Your workflows in Teams](images/04-teams-workflows-your-workflows.png)

On the overview page, click **Copy webhook link**. This is the URL your PL/SQL package will POST to.

![Copy webhook link](images/05-teams-workflows-copy-webhook-link.png)

The overview page also states the rules of the webhook: the message must be an **adaptive card or message card formatted payload**, **only POST requests are accepted**, and the **maximum payload is 256 KB**.

> The link contains a signature (`sig=`) that works like a password. Never put it in a screenshot, a post or a repository. If it leaks, regenerate it in the flow's trigger.

### What the flow receives

The standard Teams message envelope with the card inside. The first body element is the hidden recipient:

```json
{
  "type": "message",
  "attachments": [
    {
      "contentType": "application/vnd.microsoft.card.adaptive",
      "contentUrl": null,
      "content": {
        "type": "AdaptiveCard",
        "version": "1.2",
        "body": [
          { "type": "TextBlock", "text": "person@yourcompany.com", "isVisible": false },
          { "type": "TextBlock", "text": "Your title", "weight": "Bolder", "size": "Large" }
        ]
      }
    }
  ]
}
```

---

## Part 2: The package

One package: [`sql/02_teams_notify_pkg.sql`](sql/02_teams_notify_pkg.sql). Paste your webhook link into `c_flow_url` before you run it in SQL Workshop.

| Procedure | Use it for |
|---|---|
| `send_message(email, title, message, facts)` | A bold title, an optional text and an optional table of label/value rows. Covers most notifications. |
| `send_card(email, body_elements)` | Your own Adaptive Card elements, when you need full control. The hidden recipient and the envelope are added for you. |
| `fact(title, value)` | One row of the facts table. Join several with a comma. |
| `send_welcome_onboard(employee_id)` | The example in Part 4. |

All of them **never raise an error**. A Teams problem is written to `APEX_DEBUG` and the calling transaction carries on, because a notification should never undo the business action that triggered it.

The core of the call:

```sql
l_body := '{"type":"message","attachments":[{"contentType":"application/vnd.microsoft.card.adaptive",'
       || '"contentUrl":null,"content":' || l_card || '}]}';

APEX_WEB_SERVICE.G_REQUEST_HEADERS.DELETE;
APEX_WEB_SERVICE.G_REQUEST_HEADERS(1).NAME  := 'Content-Type';
APEX_WEB_SERVICE.G_REQUEST_HEADERS(1).VALUE := 'application/json';

l_resp := APEX_WEB_SERVICE.MAKE_REST_REQUEST(
              p_url         => c_flow_url,
              p_http_method => 'POST',
              p_body        => l_body);
```

### Do not use the global APEX_JSON writer here

My first version built the request with `APEX_JSON.INITIALIZE_CLOB_OUTPUT`, `OPEN_OBJECT`, `WRITE` and `CLOSE_OBJECT`. Saving an Interactive Grid then failed with **`JSON.WRITER.CLOSE_OBJECT`**. Those procedures share one global JSON writer with APEX itself, and APEX is using it to write the grid's own response while it saves. Resetting it in the middle breaks the grid.

`APEX_JSON.STRINGIFY` is safe. It only returns escaped text and touches no global state. Every value in the card goes through it, so a name like `O'Brien` cannot break the JSON.

---

## Part 3: Send your first message

In SQL Workshop → SQL Commands, with **your own work email**:

```sql
BEGIN
    TEAMS_NOTIFY_PKG.send_message(
        p_email   => 'you@yourcompany.com',
        p_title   => 'Hello from Oracle APEX',
        p_message => 'If you can read this in Teams, the integration works.');
END;
/
```

Open Teams with your work account. The message comes from the **Workflows** bot. With a facts table:

```sql
BEGIN
    TEAMS_NOTIFY_PKG.send_message(
        p_email   => 'you@yourcompany.com',
        p_title   => 'Order 1001 is ready',
        p_message => 'Your order has been packed.',
        p_facts   => TEAMS_NOTIFY_PKG.fact('Order',  '1001')  || ',' ||
                     TEAMS_NOTIFY_PKG.fact('Items',  '3')     || ',' ||
                     TEAMS_NOTIFY_PKG.fact('Total',  '49.90'));
END;
/
```

---

## Part 4: Example, a welcome message for every new employee

Add a row in an editable Interactive Grid, press **Save**, and the new employee gets a personal "Welcome onboard" message with their basic details.

### The database

The example uses the HR sample tables `EMPLOYEES`, `JOBS` and `DEPARTMENTS` ([`sql/01_prepare.sql`](sql/01_prepare.sql)):

- `EMAIL` must hold a real work email, because that is where the message goes. The HR sample allows only 25 characters, so widen it: `ALTER TABLE EMPLOYEES MODIFY (EMAIL VARCHAR2(100));`
- `EMPLOYEE_ID` must be generated by the database, because the grid inserts new rows without an id (an identity column, or a column default on a sequence).

### The grid page

1. **Create Page → Interactive Grid** on `EMPLOYEES`, editing enabled, primary key `EMPLOYEE_ID`.
2. Make the id columns friendly Select Lists that show names and save ids:

| Column | List of values query |
|---|---|
| `JOB_ID` | `select job_title d, job_id r from jobs order by 1` |
| `DEPARTMENT_ID` | `select department_name d, department_id r from departments order by 1` |
| `MANAGER_ID` | `select first_name \|\| ' ' \|\| last_name d, employee_id r from employees order by 1` |

3. Check that the generated save process (**Interactive Grid - Automatic Row Processing (DML)**) has **Return Primary Key(s) after Insert** turned on, so the new id reaches the next process.
4. Add a process under Processing:

| Property | Value |
|---|---|
| Name | `Send Welcome Teams Message` |
| Type | Execute Code |
| Editable Region | the Employees grid |
| Sequence | higher than the save process |

```sql
begin
    if :APEX$ROW_STATUS = 'C' then            -- C = created row; U = updated; D = deleted
        teams_notify_pkg.send_welcome_onboard(:EMPLOYEE_ID);
    end if;
end;
```

With an Editable Region set, the code runs once for every row that was changed, and `:APEX$ROW_STATUS` tells you what happened to that row. Only created rows send a message, so edits and deletes stay quiet. If someone adds three rows and presses **Save** once, three people get their message.

![The process on the page](images/07-page4-process-code.png)

### Try it

Run the page, click **Add Row**, fill in a new employee (use **your own work email** for the first test), and press **Save**.

![The grid with the new employee](images/06-page4-grid-add-row.png)

Open Teams with your work account:

![The welcome message in Teams](images/08-teams-welcome-card.png)

---

## More places to use it

The same call works anywhere you can run PL/SQL:

```sql
-- a record was assigned to someone
TEAMS_NOTIFY_PKG.send_message(:P10_ASSIGNEE_EMAIL, 'New task assigned',
    'You were assigned "' || :P10_TASK_NAME || '".');

-- an approval is waiting
TEAMS_NOTIFY_PKG.send_message(l_manager_email, 'Approval needed',
    p_facts => TEAMS_NOTIFY_PKG.fact('Request', l_request_no) || ',' ||
               TEAMS_NOTIFY_PKG.fact('Amount',  l_amount));

-- a scheduled job failed
TEAMS_NOTIFY_PKG.send_message(l_admin_email, 'Nightly load failed', SQLERRM);
```

---

## Troubleshooting

| What you see | Likely cause |
|---|---|
| Flow run fails on the Teams action, recipient and card show `null` | The payload shape does not match what the flow reads. Send the standard envelope with the recipient in the first hidden text block, as the package does. |
| `JSON.WRITER.CLOSE_OBJECT` when saving a grid | Code inside the save is using the global `APEX_JSON` writer. Use `APEX_JSON.STRINGIFY` only. |
| No message, no flow run | The call never reached the flow. Turn on Debug and look for `TEAMS_NOTIFY_PKG`: check the webhook link and that your service allows outbound HTTPS. |
| Flow run is green but no message in Teams | The recipient is not a user in your tenant (a personal `@outlook.com` address, for example), or the Flow bot is blocked for that user. |
| HTTP 400 / 401 in Debug | The link's `sig=` part is missing or was regenerated. Copy the link again. |
| `ORA-02292` when deleting an employee (example) | The person is a manager of someone else, or of a department. Reassign first. |

## Things to know

- **The message is sent before the page commits.** If something later in the same request fails and rolls back, the person has still received it. For a stricter design, record the notification and send it from a background job after the commit.
- **A 2xx answer means the flow received the request**, not that Teams has already shown it.
- **The flow runs as the account that created it.** Use a service account beyond a demo.
- **Keep the webhook link out of source control.** In a real project, store it in a protected place and read it at run time.
- **Payload limit:** the webhook accepts a maximum of 256 KB.

## Files

| File | What it is |
|---|---|
| `sql/01_prepare.sql` | Preparation for the employee example (wider `EMAIL`, automatic id) |
| `sql/02_teams_notify_pkg.sql` | The package |
| `images/` | The eight screenshots used above (account names and other chats are blurred) |
