-- =============================================================================
-- TEAMS_NOTIFY_PKG: send messages to people in Microsoft Teams from Oracle APEX
--
-- One package, three ways to use it:
--   send_message         a title, an optional text and an optional table of facts
--   send_card            your own Adaptive Card elements, for full control
--   send_welcome_onboard an example built on send_message: welcome a new employee
--
-- How it reaches the person: the Adaptive Card's FIRST body element is a hidden text block holding the
-- recipient's email, and the Power Automate flow takes the recipient from it. The card is wrapped in the
-- standard Teams message envelope and POSTed to the flow's webhook link.
--
-- Run in SQL Workshop > SQL Scripts. No tables are created.
-- Before running, paste your flow's webhook link into c_flow_url.
--
-- Only APEX_JSON.STRINGIFY is used (never the global APEX_JSON writer), so it is safe to call from
-- anywhere in an APEX request, including an Interactive Grid save.
-- =============================================================================

CREATE OR REPLACE PACKAGE TEAMS_NOTIFY_PKG AS

    -- The webhook link of the Power Automate flow. It is a SECRET: never publish it.
    c_flow_url CONSTANT VARCHAR2(4000) := 'PASTE_THE_FLOW_WEBHOOK_URL_HERE';   -- CHANGE ME

    -- One "title / value" row for the facts table of send_message. Join several with a comma:
    --   p_facts => TEAMS_NOTIFY_PKG.fact('Order', '1001') || ',' || TEAMS_NOTIFY_PKG.fact('Total', '49.90')
    FUNCTION fact (p_title IN VARCHAR2, p_value IN VARCHAR2) RETURN VARCHAR2;

    -- A simple message: bold title, optional text, optional facts table.
    PROCEDURE send_message (p_email   IN VARCHAR2,
                            p_title   IN VARCHAR2,
                            p_message IN VARCHAR2 DEFAULT NULL,
                            p_facts   IN VARCHAR2 DEFAULT NULL);

    -- Your own card: p_body_elements is the comma-separated list of Adaptive Card body elements.
    -- The hidden recipient and the envelope are added for you.
    PROCEDURE send_card (p_email         IN VARCHAR2,
                         p_body_elements IN VARCHAR2);

    -- Example: welcome a new employee with their basic details (uses the EMPLOYEES, JOBS and DEPARTMENTS tables).
    PROCEDURE send_welcome_onboard (p_employee_id IN NUMBER);

END TEAMS_NOTIFY_PKG;
/

CREATE OR REPLACE PACKAGE BODY TEAMS_NOTIFY_PKG AS

    FUNCTION fact(p_title IN VARCHAR2, p_value IN VARCHAR2) RETURN VARCHAR2 IS
    BEGIN
        RETURN '{"title":' || APEX_JSON.STRINGIFY(p_title) ||
               ',"value":' || APEX_JSON.STRINGIFY(NVL(p_value, '-')) || '}';
    END fact;

    -- Builds the card with the hidden recipient first, wraps it in the Teams envelope and POSTs it.
    PROCEDURE post_card(p_email IN VARCHAR2, p_body_elements IN VARCHAR2) IS
        l_card VARCHAR2(32767);
        l_body VARCHAR2(32767);
        l_resp CLOB;
    BEGIN
        l_card :=
            '{'
         || '"type":"AdaptiveCard",'
         || '"$schema":"http://adaptivecards.io/schemas/adaptive-card.json",'
         || '"version":"1.2",'
         || '"body":['
         ||   '{"type":"TextBlock","text":' || APEX_JSON.STRINGIFY(p_email) || ',"isVisible":false}'
         ||   CASE WHEN p_body_elements IS NOT NULL THEN ',' || p_body_elements END
         || ']'
         || '}';

        l_body := '{"type":"message","attachments":[{"contentType":"application/vnd.microsoft.card.adaptive",'
               || '"contentUrl":null,"content":' || l_card || '}]}';

        APEX_WEB_SERVICE.G_REQUEST_HEADERS.DELETE;
        APEX_WEB_SERVICE.G_REQUEST_HEADERS(1).NAME  := 'Content-Type';
        APEX_WEB_SERVICE.G_REQUEST_HEADERS(1).VALUE := 'application/json';

        l_resp := APEX_WEB_SERVICE.MAKE_REST_REQUEST(
                      p_url         => c_flow_url,
                      p_http_method => 'POST',
                      p_body        => l_body);

        IF APEX_WEB_SERVICE.G_STATUS_CODE NOT BETWEEN 200 AND 299 THEN
            APEX_DEBUG.ERROR('TEAMS_NOTIFY_PKG: flow answered HTTP %s for %s. Response: %s',
                             APEX_WEB_SERVICE.G_STATUS_CODE, p_email, SUBSTR(l_resp, 1, 500));
        END IF;
    END post_card;

    PROCEDURE send_card(p_email IN VARCHAR2, p_body_elements IN VARCHAR2) IS
    BEGIN
        IF p_email IS NULL OR INSTR(p_email, '@') = 0 THEN
            APEX_DEBUG.ERROR('TEAMS_NOTIFY_PKG: no usable email, nothing sent');
            RETURN;
        END IF;
        post_card(p_email, p_body_elements);
    EXCEPTION
        WHEN OTHERS THEN
            -- a Teams failure must never undo the business transaction that called us
            APEX_DEBUG.ERROR('TEAMS_NOTIFY_PKG.SEND_CARD failed for %s: %s', p_email, SQLERRM);
    END send_card;

    PROCEDURE send_message(p_email   IN VARCHAR2,
                           p_title   IN VARCHAR2,
                           p_message IN VARCHAR2 DEFAULT NULL,
                           p_facts   IN VARCHAR2 DEFAULT NULL) IS
        l_elements VARCHAR2(32767);
    BEGIN
        l_elements := '{"type":"TextBlock","text":' || APEX_JSON.STRINGIFY(p_title)
                   || ',"weight":"Bolder","size":"Large","wrap":true}';

        IF p_message IS NOT NULL THEN
            l_elements := l_elements || ',{"type":"TextBlock","text":' || APEX_JSON.STRINGIFY(p_message)
                       || ',"wrap":true,"spacing":"Small"}';
        END IF;

        IF p_facts IS NOT NULL THEN
            l_elements := l_elements || ',{"type":"FactSet","spacing":"Medium","facts":[' || p_facts || ']}';
        END IF;

        send_card(p_email, l_elements);
    EXCEPTION
        WHEN OTHERS THEN
            APEX_DEBUG.ERROR('TEAMS_NOTIFY_PKG.SEND_MESSAGE failed for %s: %s', p_email, SQLERRM);
    END send_message;

    -- EXAMPLE: welcome a new employee
    PROCEDURE send_welcome_onboard(p_employee_id IN NUMBER) IS
        l_first   EMPLOYEES.FIRST_NAME%TYPE;
        l_last    EMPLOYEES.LAST_NAME%TYPE;
        l_email   EMPLOYEES.EMAIL%TYPE;
        l_phone   EMPLOYEES.PHONE_NUMBER%TYPE;
        l_hired   EMPLOYEES.HIRE_DATE%TYPE;
        l_job     JOBS.JOB_TITLE%TYPE;
        l_dept    DEPARTMENTS.DEPARTMENT_NAME%TYPE;
        l_manager VARCHAR2(100);
    BEGIN
        SELECT e.FIRST_NAME, e.LAST_NAME, e.EMAIL, e.PHONE_NUMBER, e.HIRE_DATE,
               j.JOB_TITLE, d.DEPARTMENT_NAME,
               TRIM(m.FIRST_NAME || ' ' || m.LAST_NAME)
          INTO l_first, l_last, l_email, l_phone, l_hired, l_job, l_dept, l_manager
          FROM EMPLOYEES e
          LEFT JOIN JOBS        j ON j.JOB_ID        = e.JOB_ID
          LEFT JOIN DEPARTMENTS d ON d.DEPARTMENT_ID = e.DEPARTMENT_ID
          LEFT JOIN EMPLOYEES   m ON m.EMPLOYEE_ID   = e.MANAGER_ID
         WHERE e.EMPLOYEE_ID = p_employee_id;

        send_message(
            p_email   => l_email,
            p_title   => 'Welcome onboard, ' || l_first || '!',
            p_message => 'We are happy to have you on the team. Here are your details:',
            p_facts   => fact('Employee ID', TO_CHAR(p_employee_id))                  || ',' ||
                         fact('Name',        TRIM(l_first || ' ' || l_last))          || ',' ||
                         fact('Job title',   l_job)                                   || ',' ||
                         fact('Department',  l_dept)                                  || ',' ||
                         fact('Manager',     l_manager)                               || ',' ||
                         fact('Start date',  TO_CHAR(l_hired, 'DD-Mon-YYYY'))         || ',' ||
                         fact('Email',       l_email)                                 || ',' ||
                         fact('Phone',       l_phone));
    EXCEPTION
        WHEN OTHERS THEN
            APEX_DEBUG.ERROR('TEAMS_NOTIFY_PKG.SEND_WELCOME_ONBOARD failed for employee %s: %s', p_employee_id, SQLERRM);
    END send_welcome_onboard;

END TEAMS_NOTIFY_PKG;
/

-- Quick tests (SQL Workshop > SQL Commands). Use a work email that is a real user in your Teams tenant.
-- BEGIN
--     TEAMS_NOTIFY_PKG.send_message(
--         p_email   => 'you@yourcompany.com',
--         p_title   => 'Hello from Oracle APEX',
--         p_message => 'If you can read this in Teams, the integration works.');
-- END;
-- /
--
-- BEGIN TEAMS_NOTIFY_PKG.send_welcome_onboard(100); END;
-- /
