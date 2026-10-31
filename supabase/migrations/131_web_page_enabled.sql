-- The sender can hide a card's web page ("The sender has chosen not to share this
-- card on the web"). On by default; every digital send / resend turns it back on
-- (send-card, resend-card); only the Sent Card switch and the Postcard Ordered
-- dialog turn it off (set-web-page-enabled). Hiding never changes expires_at.
-- RUN BEFORE deploying the functions that read or write it.

alter table cards add column if not exists web_page_enabled boolean not null default true;
