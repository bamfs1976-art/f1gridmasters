-- Migration 013_season_2027: the 2027 season, its grid and its calendar.
-- 2026 is recorded with the rules it was actually played under.
update public.seasons
   set rules = rules || jsonb_build_object('rotation', 'shift', 'no_submit', 'admin_assigned')
 where id = 2026;

insert into public.seasons(id) values (2027);

-- Grid: the 2026 line-up with Camara replacing Ocon at Haas.
insert into public.season_drivers(season_id, driver_code, team, active)
select 2027, sd.driver_code, sd.team, true
from public.season_drivers sd
where sd.season_id = 2026 and sd.active;

-- Calendar from RACES_2027. Start times are placeholders (time_confirmed = false)
-- until Jolpica publishes the schedule; apply_jolpica_schedule then sets the exact
-- time and moves the deadline. Las Vegas is stored on its UTC date (Sunday 21 Nov).
insert into public.races(season_id, round_no, official_round, name, country, circuit, starts_at, deadline_at, provisional)
select 2027, n, n, name, country, circuit, s::timestamptz, public.default_deadline(s::timestamptz), prov
from (values
 (1,'Bahrain','Bahrain','Bahrain International Circuit','2027-03-14 15:00Z',false),
 (2,'Saudi Arabia','Saudi Arabia','Jeddah Corniche Circuit','2027-03-21 17:00Z',false),
 (3,'Australia','Australia','Albert Park Circuit','2027-04-04 04:00Z',false),
 (4,'Japan','Japan','Suzuka Circuit','2027-04-11 05:00Z',false),
 (5,'China','China','Shanghai International Circuit','2027-04-18 07:00Z',false),
 (6,'Miami','USA','Miami International Autodrome','2027-05-02 20:00Z',false),
 (7,'Canada','Canada','Circuit Gilles Villeneuve','2027-05-23 18:00Z',false),
 (8,'Monaco','Monaco','Circuit de Monaco','2027-06-06 13:00Z',false),
 (9,'Portugal','Portugal','Autodromo Internacional do Algarve','2027-06-20 13:00Z',false),
 (10,'Britain','UK','Silverstone Circuit','2027-07-04 14:00Z',false),
 (11,'Austria','Austria','Red Bull Ring','2027-07-11 13:00Z',false),
 (12,'Belgium','Belgium','Circuit de Spa-Francorchamps','2027-07-25 13:00Z',false),
 (13,'Hungary','Hungary','Hungaroring','2027-08-01 13:00Z',false),
 (14,'Italy','Italy','Autodromo Nazionale Monza','2027-09-05 13:00Z',false),
 (15,'Madrid','Spain','Madrid Street Circuit (IFEMA)','2027-09-12 13:00Z',false),
 (16,'Azerbaijan','Azerbaijan','Baku City Circuit','2027-09-26 11:00Z',false),
 (17,'Türkiye','Türkiye','Istanbul Park','2027-10-03 12:00Z',true),
 (18,'Singapore','Singapore','Marina Bay Street Circuit','2027-10-10 12:00Z',false),
 (19,'USA','USA','Circuit of the Americas','2027-10-24 19:00Z',false),
 (20,'Mexico City','Mexico','Autodromo Hermanos Rodriguez','2027-10-31 20:00Z',false),
 (21,'Sao Paulo','Brazil','Autodromo Jose Carlos Pace','2027-11-07 17:00Z',false),
 (22,'Las Vegas','USA','Las Vegas Strip Circuit','2027-11-21 04:00Z',false),
 (23,'Qatar','Qatar','Lusail International Circuit','2027-12-05 16:00Z',false),
 (24,'Abu Dhabi','UAE','Yas Marina Circuit','2027-12-12 13:00Z',false)
) t(n, name, country, circuit, s, prov);
