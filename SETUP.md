# Campus Connect backend setup

1. Create a project at https://supabase.com (region: Mumbai).
2. SQL Editor > New query > paste all of `supabase/schema.sql` > Run. (Run it once, on a new project.)
3. Add your faculty (lowercase), in the SQL Editor:

       insert into public.faculty_emails values ('name@cmrit.ac.in');

   Optional but recommended: load the official student list into `student_roster`
   (email, usn, department) using Table Editor > Import CSV. Those students are verified automatically.
4. Email codes:
   - Authentication > Emails > SMTP Settings: add your own SMTP provider (Resend, Brevo, SendGrid...).
     New free projects cannot edit email templates without it.
   - In BOTH the "Magic Link" and "Confirm signup" templates, put: `Your code is {{ .Token }}`
     and remove the link.
   - Authentication > Sign In / Providers > Email: set Email OTP length to 6.
   - Authentication > Rate Limits: raise the email limit before many students sign up.
5. Copy the Project URL and the publishable (or anon) key into `SUPABASE_URL` and
   `SUPABASE_ANON_KEY` near the top of the script in `index.html`.
   Never put the secret / service_role key in the page.
6. Host `index.html` (Netlify, Vercel, GitHub Pages) or test locally with `python -m http.server`.

## Test before launch
- A faculty mail ID can use the Faculty tab; a student mail ID cannot.
- A new student sees no marks until faculty presses "Verify USN"
  (Faculty > Announcements & Club Approvals).
