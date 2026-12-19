-- LavaIran Phase 2 Reference Data (CORRECTED)
-- Migration: 003_reference_data.sql
--
-- CORRECTIONS APPLIED:
-- • Removed ALL placeholder prices (prices not inserted)
-- • Includes all 16 existing categories in their original sort order
-- • Set is_purchasable=FALSE on all pricing_plans by default
-- • No pricing data inserted (unconfigured plans must not be purchasable)
-- • Includes 51 states, 7 existing regional groups, 16 categories and sample cities
-- • UUID primary keys use their schema defaults; foreign keys resolve by name
-- • Billing periods remain unconfigured (0 days, disabled plans only)
-- • Ad-slot provisioning deferred pending compatible placement/targeting configuration

-- ============================================================================
-- Product Types
-- ============================================================================

INSERT INTO product_types (name, description) VALUES
  ('Directory Listing', 'Business directory listing'),
  ('Advertisement', 'Display advertisement placement');

-- ============================================================================
-- Categories (16 items)
-- ============================================================================

INSERT INTO categories (sort_order, name, slug) VALUES
  (1, 'Medical', 'medical'),
  (2, 'Dental', 'dental'),
  (3, 'Legal', 'legal'),
  (4, 'Accounting', 'accounting'),
  (5, 'Medical Billing Services', 'medical-billing-services'),
  (6, 'Technology', 'technology'),
  (7, 'Real Estate', 'real-estate'),
  (8, 'Restaurants', 'restaurants'),
  (9, 'Retail', 'retail'),
  (10, 'Travel', 'travel'),
  (11, 'Insurance', 'insurance'),
  (12, 'Automotive', 'automotive'),
  (13, 'Education', 'education'),
  (14, 'Beauty and Wellness', 'beauty-and-wellness'),
  (15, 'Home Services', 'home-services'),
  (16, 'Other Services', 'other-services');

-- ============================================================================
-- States (51 total: 50 states + Washington, DC)
-- ============================================================================

INSERT INTO states (id, code, name) VALUES
  (1, 'AL', 'Alabama'),
  (2, 'AK', 'Alaska'),
  (3, 'AZ', 'Arizona'),
  (4, 'AR', 'Arkansas'),
  (5, 'CA', 'California'),
  (6, 'CO', 'Colorado'),
  (7, 'CT', 'Connecticut'),
  (8, 'DE', 'Delaware'),
  (9, 'FL', 'Florida'),
  (10, 'GA', 'Georgia'),
  (11, 'HI', 'Hawaii'),
  (12, 'ID', 'Idaho'),
  (13, 'IL', 'Illinois'),
  (14, 'IN', 'Indiana'),
  (15, 'IA', 'Iowa'),
  (16, 'KS', 'Kansas'),
  (17, 'KY', 'Kentucky'),
  (18, 'LA', 'Louisiana'),
  (19, 'ME', 'Maine'),
  (20, 'MD', 'Maryland'),
  (21, 'MA', 'Massachusetts'),
  (22, 'MI', 'Michigan'),
  (23, 'MN', 'Minnesota'),
  (24, 'MS', 'Mississippi'),
  (25, 'MO', 'Missouri'),
  (26, 'MT', 'Montana'),
  (27, 'NE', 'Nebraska'),
  (28, 'NV', 'Nevada'),
  (29, 'NH', 'New Hampshire'),
  (30, 'NJ', 'New Jersey'),
  (31, 'NM', 'New Mexico'),
  (32, 'NY', 'New York'),
  (33, 'NC', 'North Carolina'),
  (34, 'ND', 'North Dakota'),
  (35, 'OH', 'Ohio'),
  (36, 'OK', 'Oklahoma'),
  (37, 'OR', 'Oregon'),
  (38, 'PA', 'Pennsylvania'),
  (39, 'RI', 'Rhode Island'),
  (40, 'SC', 'South Carolina'),
  (41, 'SD', 'South Dakota'),
  (42, 'TN', 'Tennessee'),
  (43, 'TX', 'Texas'),
  (44, 'UT', 'Utah'),
  (45, 'VT', 'Vermont'),
  (46, 'VA', 'Virginia'),
  (47, 'WA', 'Washington'),
  (48, 'WV', 'West Virginia'),
  (49, 'WI', 'Wisconsin'),
  (50, 'WY', 'Wyoming'),
  (51, 'DC', 'Washington, DC');

-- ============================================================================
-- Regional Groups (7 regions)
-- ============================================================================

INSERT INTO regional_groups (name, description) VALUES
  ('West', 'Alaska, Hawaii, Pacific Northwest, Mountain West'),
  ('South', 'Southeast, Mid-Atlantic South, Texas'),
  ('Mountain', 'Rocky Mountain, Southwest'),
  ('Midwest', 'Great Lakes, North Central'),
  ('Central', 'Great Plains, South Central'),
  ('Northeast', 'New England, Mid-Atlantic'),
  ('Mid-Atlantic', 'Delaware, Maryland, New Jersey, Pennsylvania, Virginia, Washington DC');

-- ============================================================================
-- Regional Group States (map states to regions)
-- ============================================================================

INSERT INTO regional_group_states (region_id, state_id)
SELECT r.id, m.state_id
FROM (VALUES
  -- West (1)
  ('West', 2),   -- AK
  ('West', 11),  -- HI
  ('West', 5),   -- CA
  ('West', 37),  -- OR
  ('West', 47),  -- WA
  
  -- South (2)
  ('South', 1),   -- AL
  ('South', 4),   -- AR (previously omitted)
  ('South', 9),   -- FL
  ('South', 10),  -- GA
  ('South', 17),  -- KY
  ('South', 18),  -- LA
  ('South', 24),  -- MS
  ('South', 33),  -- NC
  ('South', 40),  -- SC
  ('South', 42),  -- TN
  ('South', 46),  -- VA
  ('South', 48),  -- WV
  
  -- Mountain (3)
  ('Mountain', 3),   -- AZ
  ('Mountain', 6),   -- CO
  ('Mountain', 12),  -- ID
  ('Mountain', 26),  -- MT
  ('Mountain', 28),  -- NV
  ('Mountain', 31),  -- NM
  ('Mountain', 44),  -- UT
  ('Mountain', 50),  -- WY
  
  -- Midwest (4)
  ('Midwest', 13),  -- IL
  ('Midwest', 14),  -- IN
  ('Midwest', 15),  -- IA
  ('Midwest', 22),  -- MI
  ('Midwest', 23),  -- MN
  ('Midwest', 34),  -- ND
  ('Midwest', 35),  -- OH
  ('Midwest', 41),  -- SD
  ('Midwest', 49),  -- WI
  
  -- Central (5)
  ('Central', 16),  -- KS
  ('Central', 25),  -- MO
  ('Central', 27),  -- NE
  ('Central', 36),  -- OK
  ('Central', 43),  -- TX
  
  -- Northeast (6)
  ('Northeast', 7),   -- CT (previously omitted; New England)
  ('Northeast', 19),  -- ME
  ('Northeast', 21),  -- MA
  ('Northeast', 29),  -- NH
  ('Northeast', 39),  -- RI
  ('Northeast', 45),  -- VT
  
  -- Mid-Atlantic (7)
  ('Mid-Atlantic', 8),   -- DE
  ('Mid-Atlantic', 20),  -- MD
  ('Mid-Atlantic', 30),  -- NJ
  ('Mid-Atlantic', 32),  -- NY
  ('Mid-Atlantic', 38),  -- PA
  ('Mid-Atlantic', 46),  -- VA
  ('Mid-Atlantic', 51)  -- DC
) AS m(region_name, state_id)
JOIN regional_groups r ON r.name = m.region_name;

-- ============================================================================
-- Pricing Plans (WITHOUT prices - unconfigured by default)
-- ============================================================================

-- The existing plan names are retained. IDs are generated by the schema.
-- 0 is an unconfigured billing-period sentinel, not a valid sale duration.
-- All plans remain disabled until a real billing period and price are configured.
INSERT INTO pricing_plans (product_type_id, name, description, billing_period, is_purchasable)
SELECT p.id, v.name, v.description, 0, FALSE
FROM (VALUES
  ('Directory Listing', 'Free Listing', 'Basic business directory listing'),
  ('Directory Listing', 'Premium Listing', 'Premium business directory listing'),
  ('Advertisement', 'Homepage Banner', 'Homepage banner advertisement'),
  ('Advertisement', 'Homepage Sidebar', 'Homepage sidebar advertisement'),
  ('Advertisement', 'Homepage Featured', 'Homepage featured advertisement'),
  ('Advertisement', 'Directory Banner', 'Directory page banner advertisement'),
  ('Advertisement', 'Directory Sidebar', 'Directory page sidebar advertisement'),
  ('Advertisement', 'Directory Featured', 'Directory page featured advertisement')
) AS v(product_name, name, description)
JOIN product_types p ON p.name = v.product_name;

-- ============================================================================
-- Advertisement Slots (configuration deferred)
-- ============================================================================
-- The original seed used unsupported ad_size values (banner/sidebar/featured,
-- regional-banner/state-banner), and nonexistent columns targeting_type,
-- rotation_max and created_by_admin_id. It also attempted category-targeted
-- slots, while the existing ad_slots schema supports nationwide/region/state.
-- Do not silently translate these into sellable inventory.
-- Preserve the requested fixed/rotating placement design for later configuration
-- using the actual size enum (small/medium/large) and supported targeting rules.
-- No ad slots are seeded by this migration; configure or use local test fixtures
-- after placement and category-targeting rules are confirmed.

-- ============================================================================
-- Cities (sample - can be expanded)
-- Note: This table supports filtering by state and city
-- ============================================================================

-- A representative sample of major cities; some states have no city seed yet
-- In production, this would include all significant cities

INSERT INTO cities (state_id, name) VALUES
  -- Alabama
  (1, 'Birmingham'),
  (1, 'Montgomery'),
  (1, 'Mobile'),
  
  -- Arizona
  (3, 'Phoenix'),
  (3, 'Tucson'),
  (3, 'Mesa'),
  
  -- California
  (5, 'Los Angeles'),
  (5, 'San Francisco'),
  (5, 'San Diego'),
  (5, 'Sacramento'),
  
  -- Colorado
  (6, 'Denver'),
  (6, 'Boulder'),
  (6, 'Colorado Springs'),
  
  -- Connecticut
  (7, 'Hartford'),
  (7, 'New Haven'),
  (7, 'Bridgeport'),
  
  -- Delaware
  (8, 'Wilmington'),
  (8, 'Dover'),
  (8, 'Newark'),
  
  -- Florida
  (9, 'Miami'),
  (9, 'Orlando'),
  (9, 'Tampa'),
  (9, 'Jacksonville'),
  
  -- Georgia
  (10, 'Atlanta'),
  (10, 'Augusta'),
  (10, 'Savannah'),
  
  -- Hawaii
  (11, 'Honolulu'),
  
  -- Illinois
  (13, 'Chicago'),
  (13, 'Springfield'),
  (13, 'Peoria'),
  
  -- Indiana
  (14, 'Indianapolis'),
  (14, 'Fort Wayne'),
  (14, 'Evansville'),
  
  -- Iowa
  (15, 'Des Moines'),
  (15, 'Cedar Rapids'),
  (15, 'Davenport'),
  
  -- Kansas
  (16, 'Kansas City'),
  (16, 'Topeka'),
  (16, 'Wichita'),
  
  -- Kentucky
  (17, 'Louisville'),
  (17, 'Lexington'),
  (17, 'Bowling Green'),
  
  -- Louisiana
  (18, 'New Orleans'),
  (18, 'Baton Rouge'),
  (18, 'Shreveport'),
  
  -- Maine
  (19, 'Portland'),
  (19, 'Lewiston'),
  (19, 'Auburn'),
  
  -- Maryland
  (20, 'Baltimore'),
  (20, 'Annapolis'),
  (20, 'College Park'),
  
  -- Massachusetts
  (21, 'Boston'),
  (21, 'Worcester'),
  (21, 'Springfield'),
  
  -- Michigan
  (22, 'Detroit'),
  (22, 'Grand Rapids'),
  (22, 'Ann Arbor'),
  
  -- Minnesota
  (23, 'Minneapolis'),
  (23, 'St. Paul'),
  (23, 'Rochester'),
  
  -- Mississippi
  (24, 'Jackson'),
  (24, 'Gulfport'),
  (24, 'Biloxi'),
  
  -- Missouri
  (25, 'Kansas City'),
  (25, 'St. Louis'),
  (25, 'Springfield'),
  
  -- Montana
  (26, 'Billings'),
  (26, 'Missoula'),
  (26, 'Great Falls'),
  
  -- Nebraska
  (27, 'Omaha'),
  (27, 'Lincoln'),
  (27, 'Bellevue'),
  
  -- Nevada
  (28, 'Las Vegas'),
  (28, 'Reno'),
  (28, 'Henderson'),
  
  -- New Hampshire
  (29, 'Manchester'),
  (29, 'Nashua'),
  (29, 'Concord'),
  
  -- New Jersey
  (30, 'Newark'),
  (30, 'Jersey City'),
  (30, 'Paterson'),
  
  -- New Mexico
  (31, 'Albuquerque'),
  (31, 'Santa Fe'),
  (31, 'Las Cruces'),
  
  -- New York
  (32, 'New York City'),
  (32, 'Buffalo'),
  (32, 'Rochester'),
  (32, 'Albany'),
  
  -- North Carolina
  (33, 'Charlotte'),
  (33, 'Raleigh'),
  (33, 'Greensboro'),
  
  -- North Dakota
  (34, 'Bismarck'),
  (34, 'Fargo'),
  (34, 'Grand Forks'),
  
  -- Ohio
  (35, 'Columbus'),
  (35, 'Cleveland'),
  (35, 'Cincinnati'),
  
  -- Oklahoma
  (36, 'Oklahoma City'),
  (36, 'Tulsa'),
  (36, 'Norman'),
  
  -- Oregon
  (37, 'Portland'),
  (37, 'Eugene'),
  (37, 'Salem'),
  
  -- Pennsylvania
  (38, 'Philadelphia'),
  (38, 'Pittsburgh'),
  (38, 'Allentown'),
  
  -- Rhode Island
  (39, 'Providence'),
  (39, 'Warwick'),
  (39, 'Cranston'),
  
  -- South Carolina
  (40, 'Charleston'),
  (40, 'Columbia'),
  (40, 'Greenville'),
  
  -- South Dakota
  (41, 'Sioux Falls'),
  (41, 'Rapid City'),
  (41, 'Aberdeen'),
  
  -- Tennessee
  (42, 'Nashville'),
  (42, 'Memphis'),
  (42, 'Knoxville'),
  
  -- Texas
  (43, 'Houston'),
  (43, 'Dallas'),
  (43, 'Austin'),
  (43, 'San Antonio'),
  
  -- Utah
  (44, 'Salt Lake City'),
  (44, 'Provo'),
  (44, 'Ogden'),
  
  -- Vermont
  (45, 'Burlington'),
  (45, 'Montpelier'),
  (45, 'Rutland'),
  
  -- Virginia
  (46, 'Richmond'),
  (46, 'Virginia Beach'),
  (46, 'Arlington'),
  
  -- Washington
  (47, 'Seattle'),
  (47, 'Spokane'),
  (47, 'Tacoma'),
  
  -- West Virginia
  (48, 'Charleston'),
  (48, 'Huntington'),
  (48, 'Wheeling'),
  
  -- Wisconsin
  (49, 'Milwaukee'),
  (49, 'Madison'),
  (49, 'Green Bay'),
  
  -- Wyoming
  (50, 'Cheyenne'),
  (50, 'Casper'),
  (50, 'Laramie'),
  
  -- Washington, DC
  (51, 'Washington');

-- ============================================================================
-- Note: Pricing is NOT inserted here (unconfigured by default)
-- ============================================================================
-- Administrators must configure pricing via pricing table with:
-- - plan_id (reference to pricing_plans.id)
-- - price_cents (positive integer cents)
-- Set the correct positive billing_period (days) on pricing_plans before enabling it.
-- - valid_from (TIMESTAMPTZ)
-- - valid_until (TIMESTAMPTZ, optional)
--
-- Only after billing period and real pricing are configured, update
-- pricing_plans.is_purchasable = TRUE for the intended plan.
--
-- This ensures no plan is accidentally offered at placeholder prices.
