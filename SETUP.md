# Setting up shared quotations

This website can keep every quotation in one shared place, so you, your teammates, and your assistant see the same list from any phone or computer. Signing in is required. Only email addresses you add are allowed to open or change anything. That rule is enforced in the database, not only on the screen.

The shared place is a free [Supabase](https://supabase.com) project (database, sign-in, and file storage for photos). Nothing in this setup needs a paid plan.

Until you finish the steps below, the site keeps working as it does today: quotations stay in that one browser only.

## How big a quotation is

Photos are shrunk in the browser before they are uploaded. The long side is kept around 1600 pixels, which is still sharp when you save the quotation as a PDF (about 500 dots per inch at the size printed on the page). Each photo is a JPEG of about **200 KB**. The words, prices, and line items are only a few dozen kilobytes, and they live in the database. The photo files live in file storage, separate from the database.

| What you save | Rough size |
| --- | --- |
| One photo | about 200 KB |
| One quotation with 6 photos | about 1.2 MB |
| 30 quotations a month, 6 photos each | about 36 MB a month, about 430 MB a year |

The free plan includes **1 GB** of file storage. At 6 photos per quotation and 30 quotations a month, that is a little over **two years**. With about 4 photos per quotation it is closer to three years. With about 8 photos it is closer to a year and a half.

Photos in Trash still use space. Permanently deleting them (Empty trash) frees that space.

The free database limit is 500 MB. It holds the text of the quotations, not the photos, so it stays small. The free plan also includes 5 GB of downloads a month. A small team opening quotations through the month stays inside that.

## 1. Create the free project

1. Go to [https://supabase.com](https://supabase.com) and create a free account.
2. Create a new project. Pick a database password and save it somewhere safe (you need it only if you ever connect with a database tool). A region close to Malaysia is a good choice.
3. Wait until the project finishes starting.

Free projects pause after about a week with no visits. Your quotations are still there. Open the project in the Supabase dashboard and click **Restore**. It wakes up in a minute or two. Using the quotation site regularly keeps it awake.

## 2. Create the tables and the access rules

1. In the project, open **SQL Editor** → **New query**.
2. Open the file `supabase/schema.sql` from this repository (on GitHub: click the file, then the copy button, or download it).
3. Paste the whole file into the query and click **Run**.
4. Open `supabase/block-signup.sql`, paste it into a new query, and click **Run**.

`block-signup.sql` stops someone from creating an account if their email is not on your list. If that second query shows an error, the first file is still doing the important job: a person who is not on the list cannot read or change quotations. You can keep going, and send the error text to whoever helps you with the site if you want that extra lock fixed.

## 3. Add yourself as the owner

In a new SQL query, paste this and change the email to the one you will sign in with. Then click **Run**.

```sql
insert into public.allowed_emails (email, role)
values ('you@example.com', 'owner');
```

Use the real address, in lower case. You can add teammates from the website after you sign in. This first one has to be done here.

## 4. Turn on email sign-in

1. Open **Authentication** → **Sign In / Providers** (it may be labelled **Providers**).
2. Open **Email** and make sure it is enabled.
3. Turn **Confirm email** off. The allowed list is what keeps strangers out, and turning this off means each person can sign in as soon as they create a password. If you leave it on, each person must click a link in their inbox before the first sign-in.
4. Open **Authentication** → **URL Configuration**.
5. Set **Site URL** to `https://mikeventures.github.io/quote-builder/`
6. Under **Redirect URLs**, add that same address.

### Google sign-in (optional)

Email and password is enough. To also show "Continue with Google":

1. In **Authentication** → **Sign In / Providers**, enable **Google**.
2. In Google Cloud (free), create an OAuth client of type **Web application**.
3. Under **Authorized redirect URIs**, paste the callback URL Supabase shows on the Google provider page. It looks like `https://YOUR-PROJECT.supabase.co/auth/v1/callback`.
4. Copy the Google client ID and client secret into the Supabase Google provider and save.

## 5. Paste the project URL and the public key

1. In Supabase, open **Project Settings** → **API Keys** (or the **Connect** dialog).
2. Copy the **Project URL**. It looks like `https://abcdefgh.supabase.co`.
3. Copy the **publishable** key. It starts with `sb_publishable_`. On an older project the same kind of key is labelled **anon** and is a long value starting with `eyJ`. Either one is the public key.
4. Leave the **secret** key and the **service_role** key in the dashboard. Those keys skip the access rules. They must not go in the website.
5. On GitHub, open this repository, open `config.js`, click the pencil to edit, and paste the two values inside the quotes:

```javascript
window.QUOTE_BUILDER_CONFIG = {
  supabaseUrl: "https://abcdefgh.supabase.co",
  supabaseAnonKey: "sb_publishable_..."
};
```

6. Commit that change to the **main** branch (the branch GitHub Pages publishes). The publishable key is meant to be in the website. The access rules decide who can actually see quotations.

If the quotation list stays empty after a successful sign-in, open **Integrations** → **Data API** and make sure these are exposed: the tables `quotes`, `line_items`, `allowed_emails`, and `counters`, and the functions `save_quote_body`, `my_access`, `increment_counter`, and `raise_counter_at_least`.

## 6. Create your account and add the team

1. Open [https://mikeventures.github.io/quote-builder/](https://mikeventures.github.io/quote-builder/).
2. Choose **Create account**, using the same email you inserted in step 3, and a password of at least 6 characters.
3. You should land on the quotation list, with your email at the top and a **People** button.
4. Click **People**, type a teammate's email, and click **Add email**.
5. That person opens the same website and chooses **Create account** with that exact email.

Removing an email in **People** cuts off their access, including on a phone that was already signed in.

## 7. Move the quotations you already have

Use the **same browser on the same computer** that already has the quotations.

1. Sign in on that browser.
2. Click **Import N saved in this browser**.
3. Confirm. New quotations are uploaded. If the same quotation is already online and was saved more recently, the online copy is kept. The copies in the browser are left in place.

The other way, from any signed-in device: on the browser that has the quotations, click **⇩ Backup** and save the JSON file. On the signed-in site, click **⇧ Restore** and choose that file. Same rule: a newer copy that is already online is kept.

Backup, Restore, PDF, Excel, the tracker sheet, and the M/RQ and M/IV numbers all keep working. Numbers are shared, so two people creating a quotation at the same time still get different numbers.

If two people edit the same quotation at the same time, the last save is the one that stays.

## If someone cannot sign in

- Their email has to be added under **People** before they choose Create account.
- The email must match, including dots and spelling.
- If the page says the sign-in library did not load, check the internet connection and reload.
- If Supabase shows the project as paused, click **Restore** in the dashboard and wait a minute.
