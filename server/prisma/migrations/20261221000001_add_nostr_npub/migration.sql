-- ЧАРО-ID (npub1…) пользователя: публикуется по желанию, чтобы друзья
-- могли найти адресата по номеру телефона и писать через интернет (Nostr)
ALTER TABLE "users" ADD COLUMN "nostr_npub" VARCHAR(64);
CREATE UNIQUE INDEX "users_nostr_npub_key" ON "users"("nostr_npub");
