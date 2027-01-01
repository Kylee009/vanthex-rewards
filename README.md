# VANTHEX ESPORTS [VTX] — GitHub Pages + Supabase (No npm)

This is a **static HTML website**. It does not use React, Vite, Node.js, npm, a build step, or a local development server. GitHub Pages serves `index.html` directly. Supabase provides authentication, database, private screenshot storage, public profile/announcement media, and realtime chat/announcements.

## Files to upload

Keep this structure in the root of your GitHub repository:

```text
/index.html
/vanthex-logo.webp
/README.md
/supabase/schema.sql
/supabase/updates-referrals-membership.sql
```

Do not upload the old `src/`, `package.json`, `vite.config.js`, or npm workflow. They are not used by this static version. The VANTHEX logo is also embedded directly in `index.html`, so the visible site logo does not depend on an external image path.

## Part A — Create Supabase backend

1. Open https://supabase.com/ and sign in or create a free account.
2. Select **New project**. Name it `VANTHEX-REWARDS`, choose a strong database password, select a nearby region, and create the project.
3. Wait until the project is ready.
4. In the Supabase project, open **SQL Editor** → **New query**.
5. Open this repository file `supabase/schema.sql`, copy all its contents, paste into SQL Editor, and click **Run**.
6. Create another SQL query. Open `supabase/updates-referrals-membership.sql`, copy all its contents, paste, and click **Run**. This second script adds the `None` violation choice, referral tracking/bonus approval, and clan membership dates. It is safe to run again.
7. Open **Project Settings** → **API** (or **API Keys**). Copy:
   - Project URL
   - Public `anon` key / publishable key

**Never use or publish the `service_role` key or a secret key in `index.html`.** The browser needs only the public anon/publishable key; database security is enforced by Row Level Security and restricted RPC functions.

## Part B — Connect index.html to Supabase

1. Open `index.html` in the GitHub editor after uploading it, or edit it locally with Notepad.
2. Search for `SUPABASE_URL` and `SUPABASE_ANON_KEY` near the bottom of the file.
3. Replace the placeholder values with your Supabase Project URL and public anon/publishable key. Keep the single quotes around each value.
4. Save and commit the change.

Example format (replace with your own values):

```js
const SUPABASE_URL='https://YOUR-PROJECT-REF.supabase.co';
const SUPABASE_ANON_KEY='YOUR_PUBLIC_ANON_OR_PUBLISHABLE_KEY';
```

## Part C — Publish on GitHub Pages (no npm)

1. Open https://github.com/ and sign in.
2. Click **New repository**. Use a name such as `vanthex-rewards`. For a public free GitHub Pages site, set the repository to **Public**.
3. Create the repository.
4. On the repository page, choose **Add file** → **Upload files**.
5. Extract the supplied ZIP on your computer. Upload the files so the repository root contains `index.html`, `vanthex-logo.webp`, `README.md`, and the `supabase` folder.
6. Make sure `index.html` is at the repository root, not inside an extra nested folder.
7. Click **Commit changes**.
8. Open repository **Settings** → **Pages**.
9. Under **Build and deployment**, choose **Deploy from a branch**.
10. Choose branch `main` and folder `/ (root)`, then click **Save**.
11. Wait for GitHub Pages to publish. Your address will look like:

   `https://YOUR-GITHUB-USERNAME.github.io/vanthex-rewards/`

12. Open that URL. If you see an old version, press `Ctrl + F5` to hard-refresh.

No `npm install`, `npm run dev`, `npm run build`, Node.js, terminal, or GitHub Actions workflow is required.

## Part D — Configure Supabase login redirects

1. Return to Supabase → **Authentication** → **URL Configuration**.
2. Set **Site URL** to your full GitHub Pages URL, including the repository path and trailing slash. Example: `https://YOUR-GITHUB-USERNAME.github.io/vanthex-rewards/`.
3. Add the same URL under **Redirect URLs**.
4. Save.
5. In Authentication settings, decide whether email confirmation is enabled. If enabled, each player must confirm their email before signing in.

## Part E — Create the first administrator

1. Open your published VANTHEX website.
2. Register your own account using your administrator email, IGN, and UID.
3. Confirm your email if Supabase requires it, then sign in.
4. In Supabase → **SQL Editor**, run the following after replacing the email with your exact administrator email:

```sql
update public.profiles
set role = 'admin'
where id = (
  select id from auth.users
  where email = 'YOUR-ADMIN-EMAIL@example.com'
);
```

5. Sign out of VANTHEX and sign back in. The **Admin Control** tab should now appear.

Only the project owner should promote administrators. Never give players the admin role.

## Where admins can see member uploads

### Victory-game screenshots

- In the VANTHEX website, sign in as admin.
- Open **Admin Control**.
- Find **Victory Screenshot Verification**.
- Click **VIEW PROOF** beside a member's submission. The site creates a short-lived signed link to the private file.
- In Supabase, the original files are under **Storage** → **victory-proofs**. This bucket is private; do not make it public.

### Profile pictures and announcement media

- In Supabase, open **Storage** → **portal-media**.
- Member avatars and announcement images/videos are stored here. This bucket is public so the website can display the media.
- Payout details are stored in the claims database table, not in the Storage bucket. They are visible in the admin claim review section and should never be posted in clan chat.

## Referral program

1. A signed-in member opens **Referrals** in the website menu.
2. They enter the referred ROS Origin player's exact IGN and UID and submit.
3. The referral appears in **Admin Control** → **Referral Monitoring & Bonus Approval**.
4. The admin verifies the referral independently, then chooses **APPROVE + BONUS** or **REJECT**.
5. On approval, the admin enters the bonus amount in points. The database records the approval and credits those points to the referrer's verified reward balance. Enter `0` if no bonus is awarded.
6. Duplicate referred UIDs are blocked by a database unique index. Members can see their own referral status and awarded bonus points.

The referral bonus amount is deliberately chosen by the admin at review time; no fixed bonus amount was assumed.

## Violation and clan membership settings

- Admin Control → Player Moderation & Loyalty → **Violation** includes `None`, `Sexual Behaviour`, `Attitude Behaviour`, and `Cheating Behaviour`.
- Selecting **None** clears the player's violation and reward suspension.
- Sexual Behaviour: 3-month reward ineligibility.
- Attitude Behaviour: 1-month reward ineligibility.
- Cheating Behaviour: 6-month reward ineligibility.
- The admin form includes an optional **Clan join date**. Enter the player's actual join date to correct it; leave it blank to keep the existing date.
- The member list, leaderboard, and admin member access table show the clan membership duration.
- Existing profiles are initially assigned their account creation date as the clan join date. If an existing player joined VANTHEX earlier, an admin should correct the date in Player Moderation & Loyalty.

## Website functions

- Email/password player registration and login.
- Player profile, ROS Origin IGN, UID, and profile picture.
- Victory-point submissions with required screenshot upload; admin approval before points are credited.
- Diamond reward tiers and claims with payout details.
- Admin claim approval/rejection and payment release tracking.
- VIP 1–VIP 10 assignment and player classifications.
- Violation restrictions, including `None` to clear restrictions.
- Player deactivation/restoration.
- Announcements with image/video attachments.
- Member list and verified-points leaderboard.
- Clan chat.
- Member referrals with IGN/UID, duplicate UID prevention, admin review, and configurable bonus points.
- Clan join date and membership duration display.

## Important security and operations notes

- Victory screenshots are private. Only the owner/admin and the submitting member can read them through Storage policies.
- Profile pictures and announcement media are in a public bucket. Do not upload identity documents or payout details there.
- Admins must inspect each screenshot and verify that it represents a ROS Origin victory game before approving points.
- The site does not automatically transfer money or diamonds. Admins process payouts privately and mark them released after payment.
- Referral submissions are not automatically considered valid. Admins must verify the referred player and UID before approving a bonus.
- The `anon` key is public by design. RLS and database functions are essential. Never publish the Supabase service-role/secret key.
- The website loads the Supabase JavaScript client from jsDelivr. Players need internet access and the CDN must be reachable.

## Troubleshooting

- **Setup required screen:** check the two Supabase constants in `index.html`.
- **Logo missing:** the primary logo is embedded in `index.html`; replace the file with the supplied corrected version and hard-refresh. The standalone copy should remain named `vanthex-logo.webp`.
- **Referrals tab shows a database error:** run `supabase/updates-referrals-membership.sql` after the original `schema.sql`.
- **Admin tab missing:** promote your account with the SQL in Part E, then sign out and back in.
- **Cannot view screenshots:** confirm you are signed in as an admin and that the `victory-proofs` Storage policies from `schema.sql` exist.
- **Duplicate referral UID:** the UID has already been submitted; check the existing referral record in Admin Control.
- **Member duration is inaccurate:** correct the Clan join date in Admin Control → Player Moderation & Loyalty.
- **Changes not visible:** wait for GitHub Pages to update and press `Ctrl + F5`.

This version uses GitHub Pages and Supabase only. No npm or local server is required.

## Fix for the “Loading player profile…” screen

The updated `index.html` no longer hides profile/database errors behind an endless loading message. If the profile cannot load, it displays the actual Supabase error and a Retry button. If only the referrals table is missing, the portal can still load and shows a warning.

For an existing deployment, replace the repository-root `index.html` with this updated file and commit it. Then:

1. In Supabase SQL Editor, confirm `supabase/schema.sql` has been run successfully.
2. Confirm `supabase/updates-referrals-membership.sql` has also been run successfully after the original schema.
3. In `index.html`, confirm `SUPABASE_URL` and `SUPABASE_ANON_KEY` contain the correct project URL and public anon/publishable key (not the service-role key).
4. Wait for GitHub Pages deployment, then hard-refresh with Ctrl+F5.
5. If a profile error appears, copy the displayed error text. In Supabase, inspect Logs → API and Database for the related table or RLS error.

A common cause of the previous endless spinner was a failed `referrals` query when the referrals migration had not yet been applied. The old loader discarded that error before assigning the profile; this release fixes that behavior.


## Troubleshooting: “TypeError: Failed to fetch”

This message means the browser did not receive an HTTP response from the Supabase REST API. It does not, by itself, mean that the SQL schema is missing.

1. In Supabase, open Project Settings → API and copy the **Project URL** (not the dashboard URL).
2. In the root `index.html`, check `SUPABASE_URL` is exactly that URL, usually `https://YOUR-PROJECT-REF.supabase.co`.
3. Confirm the Supabase project is active and not paused.
4. Open the website in a private/incognito window or another network to rule out browser extensions, VPNs, DNS filters or firewall blocks.
5. In Supabase, check Logs → API for requests/errors at the time of the test.
6. If the request returns an SQL/permission error instead of “Failed to fetch”, then check `public.profiles`, its SELECT RLS policy and run the SQL files in the documented order.

Never put the Supabase `service_role` secret key in `index.html`. Only the public anon/publishable key belongs in browser code.
