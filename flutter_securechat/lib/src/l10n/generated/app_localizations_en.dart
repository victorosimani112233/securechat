// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get news_title => 'What’s new in this release';

  @override
  String get news_done => 'Continue';

  @override
  String get news_calls => 'Video call controls';

  @override
  String get news_calls_body =>
      'Background blur, screen sharing and picture-in-picture are now in one menu.';

  @override
  String get news_photos => 'Photo editing';

  @override
  String get news_photos_body =>
      'Crop photos, add drawings or text and choose the quality before sending.';

  @override
  String get news_groups => 'Group events';

  @override
  String get news_groups_body =>
      'Create events, track attendance and invite people to a group with a QR code.';

  @override
  String get news_privacy => 'Chat privacy';

  @override
  String get news_privacy_body =>
      'Set a separate password for each chat and send videos that can be viewed once.';

  @override
  String get news_notes => 'Notes and reminders';

  @override
  String get news_notes_body =>
      'Send messages to yourself or press and hold a message to set a reminder.';

  @override
  String get personal_notes => 'Message myself';

  @override
  String get jump_date => 'Jump to date';

  @override
  String get no_messages_date => 'No messages on this date';

  @override
  String get search_filters => 'Search filters';

  @override
  String get filter_person => 'Sender';

  @override
  String get filter_direct => 'Direct';

  @override
  String get remind_me => 'Remind me';

  @override
  String get reminder_body => 'Check your saved message';

  @override
  String get reminder_done => 'Reminder scheduled';

  @override
  String get reminder_failed => 'Check notification permissions and time.';

  @override
  String get photo_quality => 'Photo quality';

  @override
  String get photo_original => 'Original size';

  @override
  String get photo_standard => 'Standard';

  @override
  String get edit_photo => 'Edit photo';

  @override
  String get photo_crop => 'Crop';

  @override
  String get photo_draw => 'Draw';

  @override
  String get photo_text => 'Add text';

  @override
  String get photo_error => 'Unable to prepare photo';

  @override
  String get photo_privacy => 'Location data will be removed';

  @override
  String get poll_end => 'End poll';

  @override
  String get poll_ended => 'Poll closed';

  @override
  String get poll_deadline => 'End time';

  @override
  String get group_event => 'Group event';

  @override
  String get event_start => 'Event date';

  @override
  String get event_yes => 'Going';

  @override
  String get event_no => 'Not going';

  @override
  String get event_maybe => 'Maybe';

  @override
  String get group_link => 'Invite link and QR code';

  @override
  String get join_link => 'Join via invite link';

  @override
  String get invite_invalid => 'Invalid or expired invitation';

  @override
  String get invite_request => 'Request to join';

  @override
  String get invite_review => 'Approve join request';

  @override
  String get invite_info =>
      'Valid for 24 hours. An admin must approve each request.';

  @override
  String get screen_share => 'Share screen';

  @override
  String get stop_screen => 'Stop sharing';

  @override
  String get pip_mode => 'Picture in picture';

  @override
  String get call_blur_short => 'Blur';

  @override
  String get call_blur => 'Blur background';

  @override
  String get data_saver => 'Use less data';

  @override
  String get noise_filter => 'Noise suppression';

  @override
  String get ask_video => 'Switch to video';

  @override
  String get video_consent => 'Turn on your camera and switch to video?';

  @override
  String get video_pending => 'Waiting for response';

  @override
  String get feature_failed => 'Action could not be completed';

  @override
  String get change_chat_password => 'Change chat password';

  @override
  String get hide_keyboard => 'Hide keyboard';

  @override
  String get calls_filter_video => 'Video';

  @override
  String get calls_filter_empty => 'No calls match this filter';

  @override
  String get group_added_notification => 'You were added to a group.';

  @override
  String get group_create_failed =>
      'Could not create the group. Check your connection and try again.';

  @override
  String get group_call_active_voice => 'Voice call in progress';

  @override
  String get group_call_active_video => 'Video call in progress';

  @override
  String get group_call_join => 'Join';

  @override
  String get group_call_return => 'Return to call';

  @override
  String get group_call_join_failed =>
      'The call has ended or could not be joined.';

  @override
  String get identity_review_title => 'Verify identity';

  @override
  String get identity_review_warning =>
      'A changed identity may mean account recovery, a new device, or an attack. Before approving, compare the current SHA-256 fingerprint with this person in person or through a trusted independent channel. Do not rely on a message in this chat. They can compare your fingerprint on their device too.';

  @override
  String get identity_review_previous =>
      'Previously trusted fingerprint (SHA-256)';

  @override
  String get identity_review_current => 'Current peer fingerprint (SHA-256)';

  @override
  String get identity_review_local => 'Your fingerprint (SHA-256)';

  @override
  String get identity_review_no_previous => 'No previously trusted identity';

  @override
  String get identity_review_unchanged =>
      'The current identity matches the saved identity.';

  @override
  String get identity_review_confirm =>
      'I compared this fingerprint through a trusted independent channel.';

  @override
  String get identity_review_approve => 'Approve this identity';

  @override
  String get identity_review_approved =>
      'Identity approved. You can return to the conversation.';

  @override
  String get identity_review_stale =>
      'The identity changed during review. Reload and verify again.';

  @override
  String get identity_review_failed =>
      'Identity could not be verified. No new identity was approved.';

  @override
  String get identity_review_retry => 'Reload identity';

  @override
  String get recovery_error_expired =>
      'This verification has expired. Request a new code or start a new verification.';

  @override
  String get recovery_error_trusted_device =>
      'Recovery email enrollment requires your trusted, signed-in device. Check your session before trying again.';

  @override
  String get recovery_error_signed_in =>
      'This device is already signed in. Return to your account instead of starting another verification.';

  @override
  String get recovery_restart => 'Start a new verification';

  @override
  String get recovery_restart_warning =>
      'The previous login may already have changed your encryption identity and revoked old sessions. Restart only if retry cannot finish. A new email code and explicit identity approval will be required. If the prior login was confirmed, its identity will be retained.';

  @override
  String get recovery_login_title => 'Log in to an existing account';

  @override
  String get session_expired_title => 'Your session has ended';

  @override
  String get session_expired_body =>
      'Your messages are still on this device. Log in to the same account again to continue.';

  @override
  String get session_expired_start_over => 'Start with another account';

  @override
  String get session_expired_start_over_title =>
      'Remove the old account from this device?';

  @override
  String get session_expired_start_over_body =>
      'To create a new account, the messages, media and keys of the old account on this device are deleted. If you can log in to the old account with its recovery email, try that first; otherwise this data cannot be brought back.';

  @override
  String get session_expired_start_over_confirm => 'Delete and continue';

  @override
  String get registration_device_has_account =>
      'This device still holds an older account, so a new account could not be created. Log in to that account again, or remove it from this device with \"Start with another account\".';

  @override
  String get recovery_email_title => 'Recovery email';

  @override
  String get recovery_email_settings =>
      'Manage account recovery on this signed-in device.';

  @override
  String get recovery_login_description =>
      'Enter the email you added to your account as its recovery address. If \"also use this email for account recovery\" was ticked when you signed up, it is your sign-up email. The code is only sent to that address.';

  @override
  String get recovery_enrollment_description =>
      'Verify a recovery email from this trusted, signed-in device. Only the first email can be bound; it cannot be viewed or replaced here.';

  @override
  String get recovery_request_sent =>
      'If this email is the recovery address of an account, a six-digit code has been sent. If it does not arrive within a few minutes, check your spam folder. If it is still missing, this email is most likely not the recovery address of any account; a recovery email is added during sign-up or in Settings.';

  @override
  String get recovery_send_code => 'Send code';

  @override
  String get recovery_verify => 'Verify code';

  @override
  String get recovery_change_email => 'Use another email or request a new code';

  @override
  String get recovery_checking => 'Checking recovery status…';

  @override
  String get recovery_retry => 'Retry';

  @override
  String get recovery_email_bound =>
      'A recovery email is verified for this account. Its address is not shown and cannot be changed here.';

  @override
  String get recovery_approval_title => 'Approve account login';

  @override
  String get recovery_identity_warning =>
      'This login creates a new encryption identity for your account. Your security number will change. Contacts should verify it again.';

  @override
  String get recovery_sessions_warning =>
      'Previous account sessions will be revoked.';

  @override
  String get recovery_history_warning =>
      'Account recovery does not restore messages. Chat history can only be restored from an existing backup.';

  @override
  String get recovery_identity_accept =>
      'I approve a new encryption identity and revocation of previous sessions.';

  @override
  String get recovery_login_accept =>
      'I approve this login and revocation of previous sessions.';

  @override
  String get recovery_complete => 'Approve and log in';

  @override
  String get recovery_pending_description =>
      'A previously approved login is being completed. Retrying resumes that same login without creating another identity.';

  @override
  String get recovery_resume_unavailable =>
      'The pending login could not be resumed. Keep the data on this device and try again or contact support.';

  @override
  String get recovery_error_rate_limit =>
      'Too many attempts. Please wait before trying again.';

  @override
  String get recovery_error_rejected =>
      'Recovery could not be verified. Check your details or request a new code.';

  @override
  String get recovery_error_generic =>
      'Recovery could not be completed. Please try again.';

  @override
  String get recovery_registration_existing =>
      'An account with this phone number already exists. Log in to it from \"Log in to an existing account\" with its recovery email, or use a different number for a new account.';

  @override
  String get auth_login_unavailable =>
      'An existing account cannot be accessed through registration. Existing-account login is not available yet. Keep your signed-in device and contact your administrator.';

  @override
  String get auth_setup_failed =>
      'Account setup did not complete. Contact your administrator before registering again. A new attempt requires a new email code.';

  @override
  String get auth_bind_recovery_email =>
      'Also use this email for account recovery';

  @override
  String get auth_bind_recovery_email_hint =>
      'If you lose access on this phone, you can sign back in with a code sent to this address.';

  @override
  String notification_private_summary(int messageCount, int chatCount) {
    String _temp0 = intl.Intl.pluralLogic(
      messageCount,
      locale: localeName,
      other: '$messageCount messages',
      one: '1 message',
    );
    String _temp1 = intl.Intl.pluralLogic(
      chatCount,
      locale: localeName,
      other: '$chatCount chats',
      one: '1 chat',
    );
    return '$_temp0 from $_temp1';
  }

  @override
  String get app_name => 'ELÇİM';

  @override
  String get group_info => 'Group Info';

  @override
  String get group_settings => 'Group Settings';

  @override
  String get add_member => 'Add Member';

  @override
  String members_count(num arg1) {
    return 'Members ($arg1)';
  }

  @override
  String get loading => 'Loading…';

  @override
  String get admin => 'Admin';

  @override
  String get you => 'You';

  @override
  String get remove_member => 'Remove Member';

  @override
  String get remove_from_group => 'Remove from Group';

  @override
  String get edit_group_name => 'Edit Group Name';

  @override
  String get group_name => 'Group Name';

  @override
  String get save => 'Save';

  @override
  String get cancel => 'Cancel';

  @override
  String get add_new_member => 'Add New Member';

  @override
  String get user_id => 'User ID';

  @override
  String get add => 'Add';

  @override
  String get remove_member_confirm => 'Remove Member';

  @override
  String remove_member_message(String arg1) {
    return 'Are you sure you want to remove $arg1 from the group?';
  }

  @override
  String get remove => 'Remove';

  @override
  String get view_info => 'View Info';

  @override
  String get onboarding_subtitle => 'Secure messaging';

  @override
  String get onboarding_e2ee_notice =>
      'Your messages are end-to-end encrypted. No one can read them.';

  @override
  String get register_title => 'Sign Up';

  @override
  String get register_subtitle => 'Enter your details to get started.';

  @override
  String get register_name_label => 'Your name';

  @override
  String get register_name_placeholder => 'e.g. John Smith';

  @override
  String get register_country_code_label => 'Code';

  @override
  String get register_phone_label => 'Phone number';

  @override
  String get register_phone_placeholder => '5XX XXX XX XX';

  @override
  String get register_start => 'Start';

  @override
  String get contacts_permission_title => 'Contacts Access Required';

  @override
  String get contacts_permission_body =>
      'Contacts access is required for the app to work. Please grant the contacts permission so we can find your contacts and enable secure messaging.';

  @override
  String get action_retry => 'Try Again';

  @override
  String get validation_name_empty => 'Enter your name';

  @override
  String validation_name_too_short(num arg1) {
    return 'At least $arg1 characters';
  }

  @override
  String validation_name_too_long(num arg1) {
    return 'At most $arg1 characters';
  }

  @override
  String get validation_name_invalid_chars =>
      'Letters, spaces, hyphens and apostrophes only';

  @override
  String get validation_country_code_empty => 'Country code empty';

  @override
  String get validation_country_code_missing_plus => 'Must start with +';

  @override
  String get validation_country_code_non_digit => 'Digits only';

  @override
  String get validation_country_code_too_short => 'At least 1 digit';

  @override
  String get validation_country_code_too_long => 'At most 4 digits';

  @override
  String get validation_phone_empty => 'Enter your phone number';

  @override
  String get validation_phone_too_short => '10 digits required';

  @override
  String get validation_phone_too_long => '10 digits only';

  @override
  String get validation_phone_non_digit => 'Digits only';

  @override
  String get otp_title => 'Verification';

  @override
  String get otp_section_title => 'Verification Code';

  @override
  String otp_description(String arg1) {
    return 'Enter the 6-digit code sent\\nto $arg1';
  }

  @override
  String get otp_incomplete_error => 'Please enter all 6 digits';

  @override
  String get otp_resend => 'Resend Code';

  @override
  String otp_resend_countdown(num arg1) {
    return 'Resend code: ${arg1}s';
  }

  @override
  String get otp_verify => 'Verify';

  @override
  String get backup_prompt_title => 'Do you have an existing backup?';

  @override
  String get backup_prompt_body =>
      'If you previously created an encrypted backup, you can restore your chats.';

  @override
  String get backup_prompt_yes => 'Yes, restore backup';

  @override
  String get backup_prompt_no => 'No, start fresh';

  @override
  String get nav_back => 'Back';

  @override
  String get email_otp_title => 'Email Verification';

  @override
  String get email_otp_step_email => 'Your email address';

  @override
  String get email_otp_step_code => 'Verification code';

  @override
  String get email_otp_description_email =>
      'Enter your email address to verify your account. We will send the code to your email.';

  @override
  String email_otp_description_code(String arg1) {
    return 'Enter the 6-digit code sent to $arg1.';
  }

  @override
  String get email_otp_email_label => 'Email';

  @override
  String get email_otp_code_label => '6-digit code';

  @override
  String get email_otp_send => 'Send Code';

  @override
  String get email_otp_change_email => 'Use a different email';

  @override
  String get email_otp_dev_skip => 'Development Mode — Skip';

  @override
  String get email_otp_invalid_email => 'Enter a valid email';

  @override
  String get email_otp_sent => 'Code sent to your email';

  @override
  String get email_otp_smtp_disabled =>
      'Email service is not configured on the server. Please contact your administrator or use Skip in development mode.';

  @override
  String get email_otp_rate_limited =>
      'Too many attempts. Please wait a few minutes.';

  @override
  String email_otp_send_error(String arg1) {
    return 'Failed to send code: $arg1';
  }

  @override
  String get email_otp_verify_failed => 'Code invalid or expired';

  @override
  String get email_otp_incomplete => 'Enter all 6 digits';

  @override
  String get create_group_title => 'New Group';

  @override
  String get create_group_action => 'Create';

  @override
  String create_group_selected_members(num arg1) {
    return 'Selected Members ($arg1)';
  }

  @override
  String get create_group_add_by_phone => 'Add by Number';

  @override
  String get create_group_user_not_found => 'User Not Found';

  @override
  String get create_group_send_invite => 'Send Invite';

  @override
  String get create_group_close => 'Close';

  @override
  String get create_group_registered_contacts => 'Registered Contacts';

  @override
  String get create_group_search_placeholder => 'Search contacts…';

  @override
  String get invite_chooser_title => 'Send invitation';

  @override
  String get cd_remove => 'Remove';

  @override
  String get cd_search => 'Search';

  @override
  String get cd_clear => 'Clear';

  @override
  String get cd_add => 'Add';

  @override
  String get cd_more => 'More';

  @override
  String get cd_connection_status => 'Connection status';

  @override
  String get cd_new_chat_action => 'Start chat';

  @override
  String get cd_member_actions => 'Member actions';

  @override
  String get network_error_title => 'Connection Error';

  @override
  String get contacts_grant_permission => 'Grant Contacts Access';

  @override
  String get contacts_invite_short => 'Invite';

  @override
  String contacts_on_elcim_section(int count) {
    return 'On ELÇİM ($count)';
  }

  @override
  String contacts_invite_section(int count) {
    return 'Invite to ELÇİM ($count)';
  }

  @override
  String get contacts_invite_section_body =>
      'These people don\'t use ELÇİM yet. You send the invitation from your own SMS app or any app you choose; the numbers are not sent to the server.';

  @override
  String get contacts_invite_friends => 'Invite friends';

  @override
  String get invite_via_sms => 'Send by SMS';

  @override
  String get invite_via_share => 'Share with another app';

  @override
  String invite_message(String link) {
    return 'Hi! Let\'s message and call each other end-to-end encrypted on ELÇİM. You can download the app here: $link';
  }

  @override
  String get invite_copied => 'Invitation copied to the clipboard.';

  @override
  String get contacts_number_not_on_elcim =>
      'This number is not registered on ELÇİM.';

  @override
  String get settings_title => 'Settings';

  @override
  String get settings_nuke_dialog_title => 'Delete All Chats';

  @override
  String get settings_nuke_dialog_body =>
      'All chats and messages will be permanently deleted. This cannot be undone.';

  @override
  String get settings_nuke_confirm => 'Delete';

  @override
  String get settings_nuke_backup_first => 'Back Up First';

  @override
  String get settings_nuke_all_data_warning =>
      'All your messages, contacts and settings will be deleted.';

  @override
  String get settings_nuke_type_to_confirm => 'Type \\\"DELETE\\\" to confirm:';

  @override
  String get settings_nuke_type_placeholder => 'DELETE';

  @override
  String get settings_chat_theme => 'Chat Theme';

  @override
  String get settings_language => 'Language';

  @override
  String get settings_backdrop => 'Background';

  @override
  String get backdrop_drifting => 'Moving pattern';

  @override
  String get backdrop_still => 'Still pattern';

  @override
  String get backdrop_plain => 'Plain';

  @override
  String get settings_fullscreen => 'Fullscreen Mode';

  @override
  String get settings_show_message_preview => 'Show message content';

  @override
  String get settings_notification_sound => 'Notification Sound';

  @override
  String get settings_incoming_call_screen => 'Incoming call screen';

  @override
  String get settings_missed_call => 'Missed call alerts';

  @override
  String get settings_battery_optimization => 'Battery optimization';

  @override
  String get settings_scheduled_messages => 'Scheduled Messages';

  @override
  String get settings_manage_scheduled => 'Manage Scheduled Messages';

  @override
  String get settings_manage_scheduled_desc =>
      'View and edit existing scheduled messages';

  @override
  String get settings_e2ee => 'End-to-end encryption';

  @override
  String get settings_e2ee_desc => 'Your messages are end-to-end encrypted';

  @override
  String get settings_last_seen => 'Last seen time';

  @override
  String get settings_message_storage => 'Message Storage Policy';

  @override
  String get settings_message_storage_desc =>
      'Messages are stored on this device only';

  @override
  String get settings_backup => 'Backup';

  @override
  String get settings_backup_desc => 'Back up chats encrypted or restore';

  @override
  String get settings_storage_usage => 'Storage';

  @override
  String get create_group_and_add => 'Create group and add people';

  @override
  String get recipient_action_failed =>
      'Could not complete the action. Please try again.';

  @override
  String group_members_skipped(String names) {
    return '$names could not be added: no encrypted connection could be set up. You can add them again from group info after they open ELÇİM.';
  }

  @override
  String get group_members_unreachable =>
      'No encrypted connection could be set up with any of the selected people. They need to open the latest version of ELÇİM.';

  @override
  String get settings_share_online => 'Share online status';

  @override
  String get settings_read_receipts => 'Read receipts';

  @override
  String get settings_read_receipts_desc =>
      'When off, you wont send read receipts or see other peoples read receipts.';

  @override
  String get message_show_more => 'Show more';

  @override
  String get message_show_less => 'Show less';

  @override
  String get chat_info_note_label => 'Note';

  @override
  String get chat_info_search_placeholder => 'Search messages…';

  @override
  String get conv_new_chat => 'New Chat';

  @override
  String get conv_new_group => 'New Group';

  @override
  String get conv_bulk_message => 'Bulk Message';

  @override
  String get conv_scheduled_messages => 'Scheduled Messages';

  @override
  String get conv_filter_all => 'All';

  @override
  String get conv_filter_unread => 'Unread';

  @override
  String get conv_filter_groups => 'Groups';

  @override
  String get conv_filter_favorites => 'Favorites';

  @override
  String get conv_archive => 'Archive';

  @override
  String get conv_delete => 'Delete';

  @override
  String get conv_info => 'Info';

  @override
  String get conv_delete_chat => 'Delete Chat';

  @override
  String get group_view_profile => 'View Profile';

  @override
  String get group_leave => 'Leave Group';

  @override
  String get group_not_member => 'You are no longer a member of this group.';

  @override
  String get group_leave_failed =>
      'Could not send the leave notification. Check your connection and try again.';

  @override
  String get chat_search_in_chat => 'Search in Chat';

  @override
  String get chat_export => 'Export Chat';

  @override
  String get action_close => 'Close';

  @override
  String get chat_custom_duration => 'Custom Duration';

  @override
  String get msg_action_reply => 'Reply';

  @override
  String get msg_action_copy => 'Copy';

  @override
  String get message_copied => 'Message copied.';

  @override
  String get msg_action_edit => 'Edit';

  @override
  String get msg_action_edit_history => 'Edit History';

  @override
  String get msg_action_info => 'Info';

  @override
  String get msg_action_forward => 'Forward';

  @override
  String get msg_action_delete_for_me => 'Delete for me';

  @override
  String get msg_delete_title => 'Delete message';

  @override
  String get msg_delete_cancel => 'Discard';

  @override
  String get msg_edit_title => 'Edit Message';

  @override
  String get sched_title => 'Scheduled Messages';

  @override
  String get sched_delete_title => 'Delete Scheduled Message';

  @override
  String get sched_delete_body =>
      'This scheduled message will be permanently deleted.';

  @override
  String get sched_tab_create => 'Create';

  @override
  String get sched_tab_existing => 'Existing';

  @override
  String get sched_message_placeholder => 'Type your message…';

  @override
  String get sched_action_edit => 'Edit';

  @override
  String get sched_action_delete => 'Delete';

  @override
  String get sched_pick_time => 'Pick Time';

  @override
  String get sched_pick_day => 'Pick Day';

  @override
  String get sched_pick_recipient => 'Pick Recipient';

  @override
  String get action_ok => 'OK';

  @override
  String get conversations_title => 'Chats';

  @override
  String get conversations_search => 'Search chats';

  @override
  String get nav_chats => 'Chats';

  @override
  String get nav_calls => 'Calls';

  @override
  String get nav_contacts => 'Contacts';

  @override
  String get chat_e2ee => 'End-to-end encrypted';

  @override
  String get archive_remove => 'Unarchive';

  @override
  String get profile_photo_change => 'Change profile photo';

  @override
  String get settings_watermark_desc => 'Show the Elçim watermark';

  @override
  String get settings_scheduled_enabled_desc => 'Enable background delivery';

  @override
  String get settings_local_data_desc =>
      'Messages, contacts, media and settings';

  @override
  String get settings_account_data_desc =>
      'Server account and all data on this device';

  @override
  String get settings_logout => 'Log out';

  @override
  String get settings_notification_preview_desc =>
      'Lock-screen notification preview';

  @override
  String get settings_default_notification_sound =>
      'Default notification sound';

  @override
  String get settings_silent => 'Silent';

  @override
  String get sound_system => 'Device default';

  @override
  String get sound_chime => 'Chime';

  @override
  String get sound_bell => 'Bell';

  @override
  String get sound_tap => 'Tap';

  @override
  String get sound_warm => 'Warm';

  @override
  String get sound_soft => 'Soft';

  @override
  String get sound_melody => 'Melody';

  @override
  String get sound_flow => 'Flow';

  @override
  String get sound_sparkle => 'Sparkle';

  @override
  String get sound_beep => 'Beep';

  @override
  String get sound_ding => 'Ding';

  @override
  String get sound_preview => 'Play sound';

  @override
  String get sound_inherit => 'Use app setting';

  @override
  String get sound_system_picker => 'More sounds on this device';

  @override
  String get sound_system_picker_desc => 'Pick any sound from system settings';

  @override
  String get settings_share_last_seen => 'Share last seen';

  @override
  String get settings_system_call_history => 'Show in Phone Recents';

  @override
  String get settings_system_call_history_desc =>
      'Include new ELÇİM calls in the Phone app’s history on this device.';

  @override
  String get settings_share_phone_number => 'Share my phone number';

  @override
  String get settings_share_phone_number_desc =>
      'Only with people I message directly, using end-to-end encryption. Previously shared numbers cannot be recalled.';

  @override
  String get settings_screen_protection => 'Screen protection enabled';

  @override
  String get camera => 'Camera';

  @override
  String get gallery => 'Gallery';

  @override
  String get profile_photo_remove => 'Remove photo';

  @override
  String get settings_delete_local_data => 'Delete all local data';

  @override
  String get settings_delete_account => 'Permanently delete account';

  @override
  String get settings_delete_account_body =>
      'Your server account and all data on this device will be deleted. This cannot be undone.';

  @override
  String get theme_system => 'System';

  @override
  String get theme_light => 'Light';

  @override
  String get theme_dark => 'Dark';

  @override
  String get settings_content_hidden => 'Message content hidden';

  @override
  String get settings_content_visible => 'Content visible';

  @override
  String get settings_block_identity_changes =>
      'Require approval on identity change';

  @override
  String get settings_block_identity_changes_desc =>
      'On: when the security number of a contact changes, the conversation stops until you verify the new identity. Off: it only stops for people whose fingerprint you verified yourself; for everyone else the conversation continues and the change appears as a notice in the chat.';

  @override
  String get settings_guide => 'Settings guide';

  @override
  String get settings_guide_summary =>
      'Explore privacy, sounds, calls, and account recovery.';

  @override
  String get guide_privacy =>
      'Choose whether people you message directly can see your phone number. You can also choose whether message content appears on your lock screen.';

  @override
  String get guide_sounds =>
      'Tap the play button beside a sound to listen. Tap its name to use it.';

  @override
  String get guide_calls =>
      'If calls do not ring while your phone is locked, check your device’s call settings here. Voice calls use the microphone. Video calls use the microphone and camera.';

  @override
  String get guide_recovery =>
      'Add and verify an email address you can access so you can sign in to your account again.';

  @override
  String get guide_backup =>
      'Create an encrypted backup to keep a copy of your chat history. You will need the backup file and its password to restore it.';

  @override
  String get guide_open_setting => 'Open this setting';

  @override
  String get guide_first_chat => 'Start your first chat';

  @override
  String get guide_phone_sharing =>
      'When you send this person a direct message, they can see your phone number.';

  @override
  String get guide_stop_sharing => 'Turn off number sharing';

  @override
  String get settings_privacy => 'Privacy';

  @override
  String get settings_last_seen_hidden => 'Last seen is not shared';

  @override
  String get settings_last_seen_shared => 'Last seen is shared';

  @override
  String get settings_fullscreen_ios_desc =>
      'iOS keeps system areas visible and uses an edge-to-edge layout';

  @override
  String get settings_fullscreen_android_desc =>
      'Hide Android system bars inside the app';

  @override
  String get settings_auto_download => 'Automatic download';

  @override
  String get settings_auto_download_desc => 'Wi-Fi and mobile data rules';

  @override
  String get settings_call_readiness => 'Call readiness';

  @override
  String get settings_call_readiness_desc =>
      'Battery, notification and lock-screen permissions';

  @override
  String get settings_bulk_message => 'Bulk message';

  @override
  String get settings_bulk_message_desc => 'Send securely to multiple chats';

  @override
  String get settings_storage_desc => 'Media and chat usage';

  @override
  String get settings_presence_immediate_desc =>
      'Changes are sent to the online presence protocol immediately';

  @override
  String get settings_screen_protection_desc =>
      'Android blocks screen capture. On iPhone, chat content is masked in screenshots.';

  @override
  String get chat_capture_unavailable =>
      'Screen protection is unavailable. Try again to open this chat content.';

  @override
  String get group_not_found => 'Group not found.';

  @override
  String get group_admin_only => 'Only admins can send messages';

  @override
  String get group_announcement_desc =>
      'Use the group as an announcement channel';

  @override
  String get mute => 'Mute';

  @override
  String get chat_lock => 'Chat lock';

  @override
  String get chat_lock_desc => 'Access with a chat password';

  @override
  String get chat_lock_create_title => 'Set chat password';

  @override
  String get chat_lock_create_body =>
      'This password will be required whenever this chat is opened on this device.';

  @override
  String get chat_lock_unlock_title => 'Unlock chat';

  @override
  String chat_lock_unlock_body(String chatName) {
    return 'Enter the password for $chatName.';
  }

  @override
  String get chat_lock_unlock_action => 'Unlock';

  @override
  String get chat_lock_wrong_password => 'Incorrect password.';

  @override
  String get chat_lock_update_failed => 'Chat lock could not be updated.';

  @override
  String get export_history => 'Export history';

  @override
  String get make_admin => 'Make admin';

  @override
  String get no_contacts_to_add => 'No saved contacts can be added.';

  @override
  String get confirmation => 'Confirmation';

  @override
  String get confirm => 'Confirm';

  @override
  String get background_unavailable => 'Background service is unavailable.';

  @override
  String get storage_service_unavailable => 'Storage service is unavailable.';

  @override
  String get edit_mode => 'Edit mode';

  @override
  String get repeat_once => 'Once';

  @override
  String get repeat_daily => 'Daily';

  @override
  String get repeat_custom => 'Custom';

  @override
  String get weekdays_short => 'Mon,Tue,Wed,Thu,Fri,Sat,Sun';

  @override
  String get schedule_days_label => 'Days';

  @override
  String get schedule_days_empty => 'Select days';

  @override
  String get delivery_time => 'Delivery time';

  @override
  String get message_content => 'Message content';

  @override
  String get recipients => 'Recipients';

  @override
  String get recipient_required => 'Select at least one person or group';

  @override
  String get schedule => 'Schedule';

  @override
  String get update => 'Update';

  @override
  String get no_scheduled_messages => 'No scheduled messages yet.';

  @override
  String get schedule_saved => 'Scheduled message saved.';

  @override
  String get form_incomplete => 'The form is incomplete.';

  @override
  String get over_wifi => 'Over Wi-Fi';

  @override
  String get over_cellular => 'Over cellular data';

  @override
  String get photos => 'Photos';

  @override
  String get videos => 'Videos';

  @override
  String get documents => 'Documents';

  @override
  String cellular_limit(num arg1) {
    return 'Cellular limit: $arg1 MB';
  }

  @override
  String get no_chats_yet => 'No chats yet';

  @override
  String storage_summary(num arg1, num arg2, String arg3) {
    return '$arg1 messages · $arg2 files · $arg3';
  }

  @override
  String get clear_media => 'Clear media';

  @override
  String clear_media_body(String arg1) {
    return 'Media and file messages in “$arg1” will be deleted. Text messages are retained.';
  }

  @override
  String get no_exports_yet => 'No exports yet';

  @override
  String message_count(num arg1) {
    return '$arg1 messages';
  }

  @override
  String get entire_chat => 'Entire chat';

  @override
  String get admin_only_screen =>
      'This screen is available only to group admins';

  @override
  String get bulk_unavailable => 'Bulk sending is unavailable.';

  @override
  String get bulk_explainer_title => 'Sent separately to each';

  @override
  String get bulk_explainer_body =>
      'The same message is sent to each selected chat as a separate message. Recipients cannot see each other and no group is created.';

  @override
  String get bulk_search_hint => 'Search people or groups';

  @override
  String bulk_selected_count(Object arg1, Object arg2) {
    return '$arg1 of $arg2 selected';
  }

  @override
  String get bulk_no_recipients => 'No chats to send to';

  @override
  String get bulk_no_results => 'No matching chats';

  @override
  String get bulk_message_required => 'Write your message first';

  @override
  String get select_all => 'Select all';

  @override
  String get group => 'Group';

  @override
  String send_to_recipients(num arg1) {
    return 'Send to $arg1 recipients';
  }

  @override
  String bulk_result(num arg1, num arg2) {
    return '$arg1 sent, $arg2 failed.';
  }

  @override
  String get encrypted_backup => 'Encrypted Backup';

  @override
  String get backup_explanation =>
      'Chats, contacts, call logs, scheduled messages and end-to-end encryption state are stored in a password-protected .elbk file. Session access keys are excluded.';

  @override
  String get create_backup => 'Create a new backup';

  @override
  String get restore_backup_file => 'Restore a backup file';

  @override
  String get backups_on_device => 'Backups on this device';

  @override
  String get no_local_backups => 'No local backups yet';

  @override
  String get backup_password => 'Backup password';

  @override
  String get backup_unavailable => 'Backup service is unavailable.';

  @override
  String get save_encrypted_backup => 'Save encrypted backup';

  @override
  String get backup_created => 'Encrypted backup created.';

  @override
  String backup_create_failed(String arg1) {
    return 'Could not create backup: $arg1';
  }

  @override
  String get backup_restored => 'Backup restored.';

  @override
  String wrong_password_attempts(num arg1) {
    return 'Wrong password. $arg1 attempts remaining.';
  }

  @override
  String get backup_deleted_after_attempts =>
      'The backup file was deleted after five incorrect attempts.';

  @override
  String get backup_delete_failed_after_attempts =>
      'Attempt limit reached; the platform could not delete the file.';

  @override
  String get password => 'Password';

  @override
  String get password_min_length => 'At least 8 characters';

  @override
  String get password_repeat => 'Repeat password';

  @override
  String get password_too_short => 'Password must be at least 8 characters.';

  @override
  String get password_mismatch => 'Passwords do not match.';

  @override
  String get restore => 'Restore';

  @override
  String get no_call_history => 'No call history yet.';

  @override
  String get video_call => 'Video call';

  @override
  String get voice_call => 'Voice call';

  @override
  String get outgoing => 'Outgoing';

  @override
  String get incoming => 'Incoming';

  @override
  String get video => 'video';

  @override
  String get voice => 'voice';

  @override
  String get missed => 'Missed';

  @override
  String get rejected => 'Rejected';

  @override
  String get busy => 'Busy';

  @override
  String get failed => 'Failed';

  @override
  String call_description(String arg1, String arg2, String arg3) {
    return '$arg1 $arg2 call$arg3';
  }

  @override
  String get recheck_status => 'Check status again';

  @override
  String get calls_ready => 'You are ready for calls';

  @override
  String get calls_readiness_missing =>
      'Complete missing items to prevent call delays';

  @override
  String get battery_optimization_desc =>
      'Reduces Doze delays for data-only push and background work';

  @override
  String get fullscreen_call_notification => 'Full-screen call notification';

  @override
  String get fullscreen_call_notification_desc =>
      'Android 14+ lock-screen call view';

  @override
  String get notification_permission => 'Notification permission';

  @override
  String get notification_permission_desc =>
      'Message and incoming call notifications';

  @override
  String get ios_call_readiness_note =>
      'On iOS, battery optimization and full-screen intent cannot be changed by the app. Incoming-call wake-up depends on APNs/CallKit and system policies.';

  @override
  String get secure_communication => 'Secure Communication';

  @override
  String get onboarding_private_subtitle => 'Your messages stay between you';

  @override
  String get onboarding_private_body =>
      'Every message is encrypted on your device; the server cannot read its content.';

  @override
  String get onboarding_direct_call => 'Direct calls';

  @override
  String get onboarding_webrtc_subtitle => 'Voice and video over WebRTC';

  @override
  String get onboarding_webrtc_body =>
      'One-to-one calls and group calls of up to 8 people connect directly between devices.';

  @override
  String get onboarding_privacy_control => 'Complete privacy control';

  @override
  String get onboarding_you_decide => 'You decide';

  @override
  String get onboarding_privacy_body =>
      'View once, disappearing messages, screen protection and group export policy.';

  @override
  String get skip => 'Skip';

  @override
  String get lets_start => 'Get started';

  @override
  String get continue_action => 'Continue';

  @override
  String get notifications => 'Notifications';

  @override
  String get notifications_permission_reason => 'For new messages and calls.';

  @override
  String get contacts_permission_reason =>
      'To discover people using hashes only.';

  @override
  String get microphone => 'Microphone';

  @override
  String get microphone_permission_reason => 'For voice and video calls.';

  @override
  String get camera_permission_reason => 'For video calls.';

  @override
  String get permissions_required => 'A few permissions are required';

  @override
  String get permissions_intro =>
      'Grant the permissions you want now; you can enable the rest later in settings.';

  @override
  String get grant_permission => 'Grant permission';

  @override
  String get permission_granted => 'Permission granted';

  @override
  String get chat_not_found => 'Chat not found.';

  @override
  String get contact_info => 'Contact Info';

  @override
  String get starred_messages => 'Starred Messages';

  @override
  String get media => 'Media';

  @override
  String get disappearing_messages => 'Disappearing messages';

  @override
  String disappearing_timer_enabled_by_you(String duration) {
    return 'You set disappearing messages to $duration.';
  }

  @override
  String get disappearing_timer_disabled_by_you =>
      'You turned off disappearing messages.';

  @override
  String disappearing_timer_enabled_by_peer(String sender, String duration) {
    return '$sender set disappearing messages to $duration.';
  }

  @override
  String disappearing_timer_disabled_by_peer(String sender) {
    return '$sender turned off disappearing messages.';
  }

  @override
  String get contact_note => 'Contact note';

  @override
  String get tap_to_add_note => 'Tap to add a note';

  @override
  String get no_records => 'No records found';

  @override
  String get add_contact_note => 'Add contact note';

  @override
  String get off => 'Off';

  @override
  String hours(num arg1) {
    String _temp0 = intl.Intl.pluralLogic(
      arg1,
      locale: localeName,
      other: '$arg1 hours',
      one: '1 hour',
    );
    return '$_temp0';
  }

  @override
  String days(num arg1) {
    String _temp0 = intl.Intl.pluralLogic(
      arg1,
      locale: localeName,
      other: '$arg1 days',
      one: '1 day',
    );
    return '$_temp0';
  }

  @override
  String files_selected(num arg1) {
    return '$arg1 files selected';
  }

  @override
  String get add_caption => 'Add a caption...';

  @override
  String get view_once => 'View once';

  @override
  String get view_once_protected => 'View once · screen protected';

  @override
  String get share => 'Share';

  @override
  String get tap_to_close_view_once => 'Tap to close · cannot be opened again';

  @override
  String file_open_failed(String arg1) {
    return 'Could not open file: $arg1';
  }

  @override
  String file_share_failed(String arg1) {
    return 'Could not share file: $arg1';
  }

  @override
  String get file => 'File';

  @override
  String get open_with_app => 'Open with app';

  @override
  String get media_not_found => 'Media file not found';

  @override
  String get call_service_unavailable => 'Call service could not be started.';

  @override
  String get locked_chat => 'Locked Chat';

  @override
  String get disable_export => 'Disable export';

  @override
  String get enable_export => 'Enable export';

  @override
  String get clear_chat => 'Clear chat';

  @override
  String get read_only_announcement =>
      'This group is an announcement channel where only admins can post.';

  @override
  String get no_matching_messages => 'No matching messages found';

  @override
  String get cancel_selection => 'Cancel selection';

  @override
  String messages_selected(num arg1) {
    return '$arg1 messages selected';
  }

  @override
  String get forward_selected => 'Forward selected';

  @override
  String get record_voice_message => 'Record voice message';

  @override
  String get poll => 'Poll';

  @override
  String get add_reaction => 'Add reaction';

  @override
  String get remove_star => 'Remove star';

  @override
  String get add_star => 'Star';

  @override
  String get unpin => 'Unpin';

  @override
  String get pin => 'Pin';

  @override
  String get choose_reaction => 'Choose reaction';

  @override
  String get delete_for_everyone => 'Delete for everyone';

  @override
  String get clear_chat_confirm => 'Clear this chat?';

  @override
  String get clear_chat_body =>
      'All messages on this device will be permanently deleted.';

  @override
  String get clear_group_history_body =>
      'Only this groups messages on this device will be deleted. The group and your membership will remain. Other members messages will not be changed.';

  @override
  String get voice_message => 'Voice message';

  @override
  String get recording_start_failed => 'Could not start recording';

  @override
  String get recording_paused => 'Recording paused';

  @override
  String get recording_active => 'Recording';

  @override
  String get send => 'Send';

  @override
  String get poll_load_failed => 'Could not load poll';

  @override
  String get single_choice => 'Single choice';

  @override
  String get multiple_choice => 'Multiple choice';

  @override
  String total_votes(num arg1) {
    return '$arg1 total votes';
  }

  @override
  String get message_info => 'Message Info';

  @override
  String get sent => 'Sent';

  @override
  String get read => 'Read';

  @override
  String get delivered => 'Delivered';

  @override
  String get send_failed_no_plaintext =>
      'Sending failed. Plaintext fallback was not used.';

  @override
  String get forward_to_chat => 'Forward to chat';

  @override
  String get read_only_chat => 'Read-only chat';

  @override
  String participant_count(num arg1) {
    return '$arg1 participants';
  }

  @override
  String get create_poll => 'Create Poll';

  @override
  String get question => 'Question';

  @override
  String option_number(num arg1) {
    return 'Option $arg1';
  }

  @override
  String get add_option => 'Add option';

  @override
  String get member_export_permission => 'Members may copy and export';

  @override
  String get admin_change_only => 'Only an admin can change this';

  @override
  String remove_member_named(String arg1) {
    return 'Remove $arg1 from the group?';
  }

  @override
  String get leave_group_confirm => 'Do you want to leave this group?';

  @override
  String get archive => 'Archive';

  @override
  String get remove_favorite => 'Remove from favorites';

  @override
  String get add_favorite => 'Add to favorites';

  @override
  String get mark_read => 'Mark as read';

  @override
  String get mark_unread => 'Mark as unread';

  @override
  String delete_chat_body(String arg1) {
    return 'Permanently delete the $arg1 chat and its messages from this device?';
  }

  @override
  String get reject => 'Reject';

  @override
  String get answer => 'Answer';

  @override
  String get unmute => 'Unmute';

  @override
  String get speaker => 'Speaker';

  @override
  String get flip_camera => 'Flip';

  @override
  String get end_call => 'End';

  @override
  String get call_preparing => 'Preparing call…';

  @override
  String get incoming_call => 'Incoming call';

  @override
  String get ringing => 'Ringing…';

  @override
  String get connecting => 'Connecting…';

  @override
  String get reconnecting => 'Reconnecting…';

  @override
  String get weak_connection_disable_video =>
      'Weak connection — turn off video and continue with audio';

  @override
  String get call_ended => 'Call ended';

  @override
  String get call_rejected => 'Call rejected';

  @override
  String get connection_failed => 'Could not connect';

  @override
  String get voice_service_unavailable =>
      'Voice message service could not be started.';

  @override
  String get voice_encrypting => 'Encrypting and sending voice message…';

  @override
  String get voice_sent => 'Voice message sent.';

  @override
  String voice_send_failed(String arg1) {
    return 'Could not send voice message: $arg1';
  }

  @override
  String get file_transfer_unavailable =>
      'File transfer service could not be started.';

  @override
  String media_pick_failed(String arg1) {
    return 'Could not select media: $arg1';
  }

  @override
  String get media_encrypting => 'Encrypting and sending media…';

  @override
  String media_send_failed(String arg1) {
    return 'Could not send media: $arg1';
  }

  @override
  String media_sent(num arg1) {
    return '$arg1 media items sent encrypted.';
  }

  @override
  String media_failed(num arg1, String arg2) {
    return '$arg1 media items failed: $arg2';
  }

  @override
  String get poll_unavailable => 'Poll service is unavailable.';

  @override
  String get poll_send_failed => 'Could not send poll.';

  @override
  String get vote_send_failed => 'Vote could not be sent securely.';

  @override
  String get pin_failed => 'No pin permission or signaling failed.';

  @override
  String get forward_service_unavailable =>
      'Message forwarding service could not start.';

  @override
  String forward_encrypting(num arg1, String arg2) {
    return 'Re-encrypting $arg1 messages for $arg2…';
  }

  @override
  String forward_encryption_result(num arg1, num arg2) {
    return '$arg1 messages forwarded; $arg2 could not be encrypted and were not sent.';
  }

  @override
  String forward_sent(num arg1) {
    return '$arg1 messages forwarded.';
  }

  @override
  String forward_partial(num arg1, num arg2) {
    return '$arg1 messages forwarded; $arg2 failed.';
  }

  @override
  String get reaction_failed => 'Could not send reaction.';

  @override
  String get edit_failed => 'Could not edit message.';

  @override
  String get delete_signal_failed => 'Could not send deletion signal.';

  @override
  String get export_unavailable => 'Export is unavailable.';

  @override
  String get chat_exported => 'Chat exported.';

  @override
  String get group_policy_unavailable => 'Group policy is unavailable.';

  @override
  String get export_disabled => 'Export disabled.';

  @override
  String get export_enabled => 'Export enabled.';

  @override
  String get chat_unmuted => 'Chat unmuted.';

  @override
  String get chat_muted => 'Chat muted.';

  @override
  String get invalid_voice_recording =>
      'A valid voice recording could not be created.';

  @override
  String get audio_not_found => 'Audio file not found';

  @override
  String get audio_play_failed => 'Could not play voice recording';

  @override
  String get opened => 'Opened';

  @override
  String get view_once_photo => 'View-once photo';

  @override
  String get media_no_longer_available => 'This media can no longer be opened';

  @override
  String get tap_to_open => 'Tap to open';

  @override
  String get attachment => 'Add attachment';

  @override
  String get dialpad => 'Open dial pad';

  @override
  String get remove_option => 'Remove option';

  @override
  String get auth_unavailable => 'Authentication service is not configured.';

  @override
  String rate_limit_seconds(num arg1) {
    return 'Too many requests. Wait $arg1 seconds.';
  }

  @override
  String get chat_cleared => 'Chat cleared.';

  @override
  String get no_registered_contacts =>
      'No registered contacts found. Grant contacts permission and refresh.';

  @override
  String get contacts_secure_directory_unavailable_title =>
      'Secure contact directory unavailable';

  @override
  String get contacts_secure_directory_unavailable_body =>
      'The server does not provide the private-directory protocol yet. No less-secure fallback was used; previously verified contacts remain only on your device.';

  @override
  String get contacts_secure_directory_server_upgrade_title =>
      'Server update required';

  @override
  String get contacts_secure_directory_server_upgrade_body =>
      'The connection succeeded, but the secure directory module is not enabled on the server. Your address-book data was not sent; try again after the server is updated.';

  @override
  String get contacts_secure_directory_verification_failed_body =>
      'Secure directory verification could not be completed. Legacy discovery was not used in order to protect your privacy.';

  @override
  String get contacts_sync_failed_body =>
      'Contact sync could not be completed. Existing secure matches on this device were left unchanged; you can try again.';

  @override
  String get clear_search => 'Clear search';

  @override
  String get conversations_archived_title => 'Archived Chats';

  @override
  String get conversations_no_results => 'No results found';

  @override
  String get conversations_no_results_body =>
      'Try a different search term or filter.';

  @override
  String get conversations_empty_body =>
      'Use the menu in the top-right to start a new secure chat.';

  @override
  String get conversation_typing => 'typing…';

  @override
  String get conversation_locked_preview => 'This chat is hidden';

  @override
  String get conversations_messages_section => 'In messages';

  @override
  String get signaling_disconnected => 'Server connection lost';

  @override
  String get connected => 'Connected';

  @override
  String get chat_online => 'online';

  @override
  String chat_last_seen(String time) {
    return 'last seen $time';
  }

  @override
  String get chat_encryption_notice => 'Messages are end-to-end encrypted.';

  @override
  String get chat_today => 'Today';

  @override
  String get chat_yesterday => 'Yesterday';

  @override
  String get chat_pin_message => 'Pin message';

  @override
  String get chat_jump_to_pin => 'Go to pinned message';

  @override
  String get chat_pinned_message => 'Pinned Message';

  @override
  String get chat_admins_only => 'Only admins can send messages';

  @override
  String get chat_message_hint => 'Write a message…';

  @override
  String get chat_scroll_bottom => 'Go to end of chat';

  @override
  String get chat_you => 'You';

  @override
  String get chat_edited => 'edited';

  @override
  String get chat_attachment_options => 'Attachment options';

  @override
  String get chat_empty_secure =>
      'There are no messages in this secure chat yet.';

  @override
  String get chat_previous_result => 'Previous result';

  @override
  String get chat_next_result => 'Next result';

  @override
  String get sending => 'Sending';

  @override
  String get return_to_call => 'Return to call';

  @override
  String get settings_open_source_licenses => 'Open-source licenses';

  @override
  String get settings_open_source_licenses_desc =>
      'Review the software licenses included in this build.';

  @override
  String get settings_about => 'About';

  @override
  String get settings_about_desc => 'Version, security notes and licenses';

  @override
  String get about_security_title => 'Security';

  @override
  String get about_security_body =>
      'Messages are end-to-end encrypted before leaving the device, and the ratchet derives a new message key for every message. The server stores neither plaintext nor conversation history; an undelivered encrypted envelope may remain only in a short-lived RAM queue until acknowledgement or expiry. The local database is encrypted with SQLCipher.';

  @override
  String get about_version => 'Version';

  @override
  String get about_connection_title => 'Connection diagnostics';

  @override
  String get about_connection_hint =>
      'Counters for this session only. No messages, contacts or addresses are recorded.';

  @override
  String get about_connection_connects => 'Connections';

  @override
  String get about_connection_failures => 'Failed attempts';

  @override
  String get about_connection_retries => 'Retries';

  @override
  String get about_connection_auth => 'Auth rejections';

  @override
  String get about_connection_last_failure => 'Last failure';

  @override
  String get about_connection_none => 'No failure recorded';

  @override
  String get about_connection_unavailable => 'No diagnostics available';

  @override
  String get call_back => 'Call back';

  @override
  String get missed_call => 'Missed call';

  @override
  String get missed_video_call => 'Missed video call';

  @override
  String get missed_voice_call => 'Missed voice call';

  @override
  String missed_call_from(Object peer) {
    return 'From $peer';
  }

  @override
  String get missed_calls_channel => 'Missed calls';

  @override
  String get missed_calls_channel_desc => 'Notifications for unanswered calls';

  @override
  String get messages_channel => 'elçim Messages';

  @override
  String get messages_channel_silent => 'elçim Messages (silent)';

  @override
  String get messages_channel_desc => 'Incoming secure message notifications';

  @override
  String get messages_channel_silent_desc => 'Muted or in-app messages';

  @override
  String get security_number_changed_blocked =>
      'The security number changed and this conversation is on hold: messages and calls will not go through. This person may have reinstalled the app. To continue, open the chat info, tap Verify identity and approve the new one.';

  @override
  String get security_number_changed =>
      'The security number changed. This person may have reinstalled the app. If unsure, verify their identity through another channel.';

  @override
  String get security_message_unreadable =>
      'A message could not be decrypted and cannot be shown. You can ask the sender to send it again.';

  @override
  String get chat_jump_to_replied_message => 'Go to the replied message';

  @override
  String get contacts_empty_body =>
      'Your contacts are matched by hash only. Anyone who uses elçim will appear here.';

  @override
  String get calls_empty_body =>
      'Calls you make and receive are listed here. Call content is never recorded.';

  @override
  String get group_unknown_member => 'Unknown member';

  @override
  String get backup_passwords_match => 'Passwords must match';

  @override
  String get sched_tab_history => 'History';

  @override
  String get sched_history_note =>
      'Sent does not mean the recipient has received or read the message.';

  @override
  String get sched_history_empty => 'No send history yet.';

  @override
  String get sched_history_locked => 'Locked conversation content';

  @override
  String get sched_history_sent => 'Sent';

  @override
  String get sched_history_partial_failure => 'Partially failed';

  @override
  String get sched_history_failed => 'Failed to send';

  @override
  String get sched_history_encryption_failed => 'Encryption failed';

  @override
  String get sched_history_delivery_failed => 'Transmission failed';

  @override
  String get sched_history_details => 'Send details';

  @override
  String get sched_history_executed_at => 'Send time';

  @override
  String get sched_history_status => 'Status';

  @override
  String get sched_history_content_omitted =>
      'Content was not saved to history for privacy.';

  @override
  String get storage_reload => 'Refresh';

  @override
  String get storage_load_failed => 'Storage information could not be loaded.';

  @override
  String get storage_filter => 'Filter files';

  @override
  String get storage_all_files => 'All files';

  @override
  String get storage_audio => 'Audio';

  @override
  String get storage_no_files => 'No media or files in this category.';

  @override
  String get storage_local_missing => 'Not on this device';

  @override
  String storage_delete_action(int arg1) {
    return 'Delete selected ($arg1)';
  }

  @override
  String storage_delete_selected(int arg1) {
    return 'The selected $arg1 media/file messages will be removed only from this device. Text messages and copies held by others are kept. This cannot be undone.';
  }

  @override
  String storage_cleanup_result(int arg1, String arg2) {
    return '$arg1 records removed · $arg2 freed';
  }

  @override
  String storage_cleanup_failed(int arg1) {
    return '$arg1 records could not be removed. Other files were updated; you can retry.';
  }

  @override
  String get safety_block => 'Block';

  @override
  String get safety_unblock => 'Unblock';

  @override
  String get safety_block_confirm_title => 'Block this contact?';

  @override
  String get safety_block_confirm_body =>
      'Blocked contacts can no longer call you or send you messages. They are not notified.';

  @override
  String get safety_blocked_notice => 'Contact blocked';

  @override
  String get safety_unblocked_notice => 'Contact unblocked';

  @override
  String get safety_blocked_banner =>
      'You blocked this contact. You can no longer send or receive messages or calls.';

  @override
  String get safety_report => 'Report';

  @override
  String get safety_report_group => 'Report group';

  @override
  String get safety_report_title => 'Why are you reporting?';

  @override
  String get safety_report_e2ee_note =>
      'Messages are end-to-end encrypted. Your report includes the account and the reason you choose, but no message content.';

  @override
  String get safety_reason_spam => 'Spam';

  @override
  String get safety_reason_harassment => 'Harassment or bullying';

  @override
  String get safety_reason_inappropriate => 'Inappropriate content';

  @override
  String get safety_reason_child_safety => 'Child safety';

  @override
  String get safety_reason_impersonation => 'Impersonation';

  @override
  String get safety_reason_other => 'Other';

  @override
  String get safety_report_note_hint => 'Add details (optional)';

  @override
  String get safety_report_also_block => 'Also block this contact';

  @override
  String get safety_report_submit => 'Send report';

  @override
  String get safety_report_sent =>
      'Report sent. Reports are reviewed within 24 hours.';

  @override
  String get safety_report_failed => 'The report could not be sent. Try again.';

  @override
  String get safety_blocked_contacts => 'Blocked contacts';

  @override
  String get safety_blocked_contacts_empty => 'No blocked contacts';

  @override
  String get legal_consent_notice =>
      'By continuing you accept the Terms of Use and the Privacy Policy.';

  @override
  String get legal_terms => 'Terms of Use';

  @override
  String get legal_privacy => 'Privacy Policy';

  @override
  String get legal_child_safety => 'Child safety standards';

  @override
  String get legal_open_failed => 'The page could not be opened.';

  @override
  String get logout_confirm_title => 'Log out?';

  @override
  String get logout_confirm_body =>
      'Logging out deletes all messages, media, call history and local backups on this device. Your account stays on the server, but your history will not come back when you log in again.';

  @override
  String get logout_no_recovery_title =>
      'You may never get back into this account';

  @override
  String get logout_no_recovery_body =>
      'This account has no recovery email. If you log out, you will not be able to sign in to this account or with this phone number again. Add a recovery email first.';

  @override
  String get logout_recovery_unknown_body =>
      'We could not check your recovery email right now. If no recovery email is linked, you will not be able to sign in to this account again after logging out.';

  @override
  String get logout_no_recovery_ack => 'I understand I may lose this account';

  @override
  String get logout_add_recovery => 'Add recovery email';

  @override
  String get logout_anyway => 'Log out anyway';

  @override
  String get call_no_answer => 'No answer';

  @override
  String get view_once_unsupported_type =>
      'This file type cannot be opened as view once.';

  @override
  String get view_once_only_photo_or_text =>
      'View once supports photos, MP4, MOV and plain text.';

  @override
  String get recipient_no_results => 'No matching contacts';

  @override
  String get contacts_sync => 'Sync contacts';

  @override
  String get unknown_contact => 'Unknown contact';

  @override
  String get not_in_contacts_banner => 'This person is not in your contacts';

  @override
  String get not_in_contacts_hint =>
      'If you do not know them, be careful before you reply.';

  @override
  String get not_in_contacts_no_number =>
      'They have not shared their number, so they cannot be added to your contacts.';

  @override
  String get add_to_contacts => 'Add to contacts';

  @override
  String get add_to_contacts_failed => 'Contacts could not be opened.';

  @override
  String get settings_share_profile_name => 'Share my profile name';

  @override
  String get settings_share_profile_name_desc =>
      'Only with people you message one-to-one, end-to-end encrypted. People who do not have you in their contacts see it as ~Name.';

  @override
  String get view_once_message => 'View once message';

  @override
  String get message_no_longer_available =>
      'This message can no longer be opened';

  @override
  String get view_once_video => 'View once video';

  @override
  String get view_once_file => 'View once file';

  @override
  String get poll_view_once_unsupported => 'Polls cannot be sent as view once.';

  @override
  String get recovery_reminder_banner =>
      'Add a recovery email so you never lose your account';

  @override
  String get identity_recovery_banner =>
      'The identity of this device no longer matches your account, so new messages cannot reach you. Sign in again with your recovery email.';

  @override
  String get profile_name_title => 'Your name';

  @override
  String get profile_name_hint => 'The name people you message will see';

  @override
  String get profile_name_add => 'Add your name';

  @override
  String get profile_name_edit => 'Change your name';

  @override
  String get profile_complete_title => 'Complete your profile';

  @override
  String get profile_complete_description =>
      'Your name and number could not be restored with your account. Enter them again so people can find you and see your name.';

  @override
  String get profile_complete_save => 'Save';

  @override
  String get profile_complete_later => 'Not now';

  @override
  String get profile_complete_phone_mismatch =>
      'This number does not match your account. Enter the number you registered with.';

  @override
  String get profile_complete_phone_taken =>
      'This number belongs to another account.';

  @override
  String get profile_complete_check_failed =>
      'Your number could not be checked. Check your connection and try again.';

  @override
  String get mention_suggestions_label => 'Members you can mention';

  @override
  String get group_description => 'Group description';

  @override
  String get group_description_add => 'Add group description';

  @override
  String get group_photo_choose => 'Choose a photo';

  @override
  String get group_photo_remove => 'Remove photo';

  @override
  String get group_photo_change => 'Change group photo';

  @override
  String conversation_draft_preview(String text) {
    return 'Draft: $text';
  }

  @override
  String get bulk_choose_recipients => 'Choose recipients';

  @override
  String get bulk_new_selection => 'Pick people one by one';

  @override
  String get bulk_saved_lists => 'Saved lists';

  @override
  String bulk_list_members(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count recipients',
      one: '1 recipient',
    );
    return '$_temp0';
  }

  @override
  String get bulk_list_save => 'Save as list';

  @override
  String get bulk_list_name => 'List name';

  @override
  String bulk_list_saved(String name) {
    return 'List “$name” saved';
  }

  @override
  String get bulk_list_delete => 'Delete list';

  @override
  String get bulk_list_error_name => 'The list name cannot be empty.';

  @override
  String get bulk_list_error_limit =>
      'You can keep up to 50 lists with up to 256 recipients each.';

  @override
  String get registration_lock_title => 'Registration lock';

  @override
  String get registration_lock_on => 'On';

  @override
  String get registration_lock_off => 'Off';

  @override
  String get registration_lock_explain =>
      'When your account is recovered on another device, this PIN is required in addition to the email code. Someone with access to your email cannot move your account without it.';

  @override
  String get registration_lock_forget_warning =>
      'If you forget the PIN you cannot recover your account on a new device. Keep it somewhere safe.';

  @override
  String get registration_lock_pin_label => 'PIN (6-12 digits)';

  @override
  String get registration_lock_pin_repeat => 'Enter the PIN again';

  @override
  String get registration_lock_pin_mismatch => 'The PINs do not match.';

  @override
  String get registration_lock_pin_invalid => 'The PIN must be 6-12 digits.';

  @override
  String get registration_lock_enable => 'Turn on registration lock';

  @override
  String get registration_lock_disable => 'Turn off registration lock';

  @override
  String get registration_lock_disable_confirm =>
      'Turn off registration lock? Your account could then be moved to a new device with the email code alone.';

  @override
  String get registration_lock_enabled_done => 'Registration lock is on.';

  @override
  String get registration_lock_disabled_done => 'Registration lock is off.';

  @override
  String get registration_lock_failed =>
      'Registration lock could not be changed. Check your connection and try again.';

  @override
  String get registration_lock_status_failed =>
      'Could not load the registration lock status.';

  @override
  String get registration_lock_enter_pin =>
      'This account has registration lock on. Enter the PIN to continue.';

  @override
  String get registration_lock_wrong_pin =>
      'Wrong PIN. Too many wrong attempts lock recovery for 24 hours.';

  @override
  String get registration_lock_locked =>
      'Too many wrong PIN attempts. Recovery is locked for 24 hours.';

  @override
  String get startup_failed => 'The app could not start.';

  @override
  String get startup_slow => 'Starting is taking longer than expected…';

  @override
  String get startup_reopen =>
      'Close and reopen the app. If the problem continues, share the diagnostic report.';

  @override
  String get startup_share_report => 'Share diagnostic report';

  @override
  String get startup_share_failed =>
      'The diagnostic report could not be shared.';

  @override
  String get file_receiving_banner => 'Downloading file…';

  @override
  String get file_sending_banner => 'Sending file…';
}
