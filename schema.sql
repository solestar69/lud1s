-- Users, Athletes, Coaches, Institutions, Videos, Contact Requests
-- + Full-text search for athletes
-- + Per-role dashboards (views) and self-edit policies (RLS)

-- Users
CREATE TABLE users (
    id UUID PRIMARY KEY,
    email VARCHAR(255) UNIQUE NOT NULL,
    first_name VARCHAR(50) NOT NULL,
    last_name VARCHAR(50) NOT NULL,
    role VARCHAR(20) NOT NULL CHECK (role IN ('athlete', 'coach', 'institution')),
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

-- Institutions
CREATE TABLE institutions (
    id SERIAL PRIMARY KEY,
    name VARCHAR(255) NOT NULL UNIQUE,
    domain_email VARCHAR(255) NOT NULL UNIQUE,
    verified BOOLEAN DEFAULT FALSE,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

-- Athletes
CREATE TABLE athletes (
    user_id UUID PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    sport VARCHAR(50),
    position VARCHAR(50),
    graduation_year INT,
    gpa NUMERIC(3,2),
    height_cm INT,
    weight_kg INT,
    school VARCHAR(255),
    verified BOOLEAN DEFAULT FALSE,
    verification_status VARCHAR(20) DEFAULT 'pending',
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

-- Coaches
CREATE TABLE coaches (
    user_id UUID PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    institution_id INT REFERENCES institutions(id),
    verified BOOLEAN DEFAULT FALSE,
    verification_status VARCHAR(20) DEFAULT 'pending',
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

-- Institution Profiles (for users.role = 'institution')
-- This is the per-user profile row your dashboard can show/edit, analogous to athletes/coaches.
CREATE TABLE institution_profiles (
    user_id UUID PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    institution_id INT REFERENCES institutions(id),
    title VARCHAR(100),
    phone VARCHAR(30),
    verified BOOLEAN DEFAULT FALSE,
    verification_status VARCHAR(20) DEFAULT 'pending',
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

-- Athlete Videos
CREATE TABLE athlete_videos (
    id SERIAL PRIMARY KEY,
    athlete_id UUID REFERENCES athletes(user_id) ON DELETE CASCADE,
    video_url TEXT NOT NULL,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

-- Contact Requests
CREATE TABLE contact_requests (
    id SERIAL PRIMARY KEY,
    coach_id UUID REFERENCES coaches(user_id) ON DELETE CASCADE,
    athlete_id UUID REFERENCES athletes(user_id) ON DELETE CASCADE,
    request_type VARCHAR(50) NOT NULL CHECK (request_type IN ('evaluation','camp','interest')),
    message TEXT,
    status VARCHAR(20) DEFAULT 'pending' CHECK (status IN ('pending','approved','rejected')),
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

-- Full-text search for athletes
ALTER TABLE athletes ADD COLUMN tsv tsvector;
CREATE FUNCTION athletes_tsv_trigger() RETURNS trigger AS $$
BEGIN
  NEW.tsv :=
    setweight(to_tsvector('english', coalesce(NEW.sport,'')), 'B') ||
    setweight(to_tsvector('english', coalesce(NEW.position,'')), 'B') ||
    setweight(to_tsvector('english', coalesce(NEW.school,'')), 'C');
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;
CREATE TRIGGER tsvectorupdate BEFORE INSERT OR UPDATE ON athletes FOR EACH ROW EXECUTE FUNCTION athletes_tsv_trigger();
CREATE INDEX idx_athletes_tsv ON athletes USING GIN(tsv);

-- Keep updated_at current on updates (Postgres doesn't auto-update it)
CREATE OR REPLACE FUNCTION public.set_updated_at()
RETURNS TRIGGER AS $$
BEGIN
  NEW.updated_at := CURRENT_TIMESTAMP;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER set_users_updated_at
  BEFORE UPDATE ON public.users
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE TRIGGER set_institutions_updated_at
  BEFORE UPDATE ON public.institutions
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE TRIGGER set_athletes_updated_at
  BEFORE UPDATE ON public.athletes
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE TRIGGER set_coaches_updated_at
  BEFORE UPDATE ON public.coaches
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE TRIGGER set_institution_profiles_updated_at
  BEFORE UPDATE ON public.institution_profiles
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE TRIGGER set_contact_requests_updated_at
  BEFORE UPDATE ON public.contact_requests
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

-- Function to handle new user creation
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS TRIGGER AS $$
DECLARE
  first_name_val VARCHAR(50);
  last_name_val VARCHAR(50);
  role_val VARCHAR(20);
BEGIN
  -- Get data from raw_user_meta_data (for signUp) or user_metadata (for OAuth)
  first_name_val := COALESCE(NEW.raw_user_meta_data->>'first_name', split_part(NEW.user_metadata->>'full_name', ' ', 1), 'Unknown');
  last_name_val := COALESCE(NEW.raw_user_meta_data->>'last_name', split_part(NEW.user_metadata->>'full_name', ' ', 2), 'User');
  role_val := COALESCE(NEW.raw_user_meta_data->>'role', 'athlete');

  INSERT INTO public.users (id, email, first_name, last_name, role)
  VALUES (NEW.id, NEW.email, first_name_val, last_name_val, role_val);

  -- Create profile based on role
  IF role_val = 'athlete' THEN
    INSERT INTO public.athletes (user_id) VALUES (NEW.id);
  ELSIF role_val = 'coach' THEN
    INSERT INTO public.coaches (user_id) VALUES (NEW.id);
  ELSIF role_val = 'institution' THEN
    INSERT INTO public.institution_profiles (user_id) VALUES (NEW.id);
  END IF;

  RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- Trigger on auth.users
CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();

-- Dashboards (read-friendly views)
CREATE OR REPLACE VIEW public.athlete_dashboard AS
SELECT
  u.id AS user_id,
  u.email,
  u.first_name,
  u.last_name,
  u.role,
  u.created_at AS user_created_at,
  u.updated_at AS user_updated_at,
  a.sport,
  a.position,
  a.graduation_year,
  a.gpa,
  a.height_cm,
  a.weight_kg,
  a.school,
  a.verified,
  a.verification_status,
  a.created_at AS athlete_created_at,
  a.updated_at AS athlete_updated_at
FROM public.users u
JOIN public.athletes a ON a.user_id = u.id
WHERE u.role = 'athlete';

CREATE OR REPLACE VIEW public.coach_dashboard AS
SELECT
  u.id AS user_id,
  u.email,
  u.first_name,
  u.last_name,
  u.role,
  u.created_at AS user_created_at,
  u.updated_at AS user_updated_at,
  c.institution_id,
  i.name AS institution_name,
  i.domain_email AS institution_domain_email,
  c.verified,
  c.verification_status,
  c.created_at AS coach_created_at,
  c.updated_at AS coach_updated_at
FROM public.users u
JOIN public.coaches c ON c.user_id = u.id
LEFT JOIN public.institutions i ON i.id = c.institution_id
WHERE u.role = 'coach';

CREATE OR REPLACE VIEW public.institution_dashboard AS
SELECT
  u.id AS user_id,
  u.email,
  u.first_name,
  u.last_name,
  u.role,
  u.created_at AS user_created_at,
  u.updated_at AS user_updated_at,
  ip.institution_id,
  i.name AS institution_name,
  i.domain_email AS institution_domain_email,
  ip.title,
  ip.phone,
  ip.verified,
  ip.verification_status,
  ip.created_at AS institution_profile_created_at,
  ip.updated_at AS institution_profile_updated_at
FROM public.users u
JOIN public.institution_profiles ip ON ip.user_id = u.id
LEFT JOIN public.institutions i ON i.id = ip.institution_id
WHERE u.role = 'institution';

-- RLS: allow each user to view/edit their own details (dashboard "ability to edit")
ALTER TABLE public.users ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.athletes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.coaches ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.institution_profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.athlete_videos ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.contact_requests ENABLE ROW LEVEL SECURITY;

-- Users can read and update their own user row (but not role/email via client; enforce in app/RPC if needed)
CREATE POLICY users_select_own
  ON public.users
  FOR SELECT
  USING (id = auth.uid());

CREATE POLICY users_update_own
  ON public.users
  FOR UPDATE
  USING (id = auth.uid())
  WITH CHECK (id = auth.uid());

-- Athletes can read and update their own athlete profile
CREATE POLICY athletes_select_own
  ON public.athletes
  FOR SELECT
  USING (user_id = auth.uid());

CREATE POLICY athletes_update_own
  ON public.athletes
  FOR UPDATE
  USING (user_id = auth.uid())
  WITH CHECK (user_id = auth.uid());

-- Coaches can read and update their own coach profile
CREATE POLICY coaches_select_own
  ON public.coaches
  FOR SELECT
  USING (user_id = auth.uid());

CREATE POLICY coaches_update_own
  ON public.coaches
  FOR UPDATE
  USING (user_id = auth.uid())
  WITH CHECK (user_id = auth.uid());

-- Institutions can read and update their own institution profile
CREATE POLICY institution_profiles_select_own
  ON public.institution_profiles
  FOR SELECT
  USING (user_id = auth.uid());

CREATE POLICY institution_profiles_update_own
  ON public.institution_profiles
  FOR UPDATE
  USING (user_id = auth.uid())
  WITH CHECK (user_id = auth.uid());

-- Athlete videos: athlete can manage their own videos
CREATE POLICY athlete_videos_select_own
  ON public.athlete_videos
  FOR SELECT
  USING (athlete_id = auth.uid());

CREATE POLICY athlete_videos_insert_own
  ON public.athlete_videos
  FOR INSERT
  WITH CHECK (athlete_id = auth.uid());

CREATE POLICY athlete_videos_update_own
  ON public.athlete_videos
  FOR UPDATE
  USING (athlete_id = auth.uid())
  WITH CHECK (athlete_id = auth.uid());

CREATE POLICY athlete_videos_delete_own
  ON public.athlete_videos
  FOR DELETE
  USING (athlete_id = auth.uid());

-- Contact requests: coaches create requests; both sides can read; coach can update status/message
CREATE POLICY contact_requests_select_participant
  ON public.contact_requests
  FOR SELECT
  USING (coach_id = auth.uid() OR athlete_id = auth.uid());

CREATE POLICY contact_requests_insert_coach
  ON public.contact_requests
  FOR INSERT
  WITH CHECK (coach_id = auth.uid());

CREATE POLICY contact_requests_update_coach
  ON public.contact_requests
  FOR UPDATE
  USING (coach_id = auth.uid())
  WITH CHECK (coach_id = auth.uid());
