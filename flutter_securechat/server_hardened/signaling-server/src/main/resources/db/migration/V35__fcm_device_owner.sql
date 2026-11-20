-- Existing encrypted tokens are backfilled by FcmTokenStore with the privacy key.
ALTER TABLE fcm_tokens ADD COLUMN device_index VARCHAR(43);
CREATE UNIQUE INDEX idx_fcm_device_owner ON fcm_tokens(device_index);
