# AMAdrive

A web app for bread delivery drivers: load the van, record sales and plastic boxes, see the day. Customers can sign in to order and see the time left before delivery. It installs on phones and keeps working with no signal.

- `index.html`, `sw.js`, `manifest.webmanifest`: the app, served by GitHub Pages with no build step
- `lang.js`: every word in the app, in English, French, German, Arabic and Dutch
- `playfair.woff2`: Playfair Display (SIL Open Font License), for titles
- `config.js`: the Supabase project URL and publishable key (never put a secret key here)
- `db/001_bread.sql`: tables and access rules. Each driver reaches only their own rounds; office accounts see all
- `db/002_customers.sql`: customers, payments and what each customer owes. Run it after `001_bread.sql`
- `db/003_accountants.sql`: the accountant role, which sees everything and changes nothing. Run it after `002_customers.sql`
- `db/004_positions.sql`: driver positions (administrators only, deleted after two months) and the monthly report. Run it after `003_accountants.sql`
- `db/005_sales_reps.sql`: fuller customer files, and drivers who can correct the customers they added. Run it after `004_positions.sql`
- `db/006_prices.sql`: a price per driver and per customer, and the customer’s country. Run it after `005_sales_reps.sql`
- `db/007_company_price.sql`: the driver’s price is what the driver pays the company per bag sold, shown apart from what customers owe. Run it after `006_prices.sql`
- `db/008_stop_sharing.sql`: the map shows at once that a driver stopped sharing. Run it after `007_company_price.sql`
- `db/009_orders.sql`: orders for drivers, the way to the customer with the time and distance left, and a position every 5 seconds. Run it after `008_stop_sharing.sql`. Routes come from routing.openstreetmap.de and addresses are looked up once with nominatim.openstreetmap.org; `router` and `finder` in `bread_settings.per` can replace them or switch them `"off"`
- `db/010_clients.sql`: each customer belongs to one driver, customers can sign in to order and follow their orders by remaining time only (the database never sends them a position, distance or route), and reports by day, week, month and year. Run it after `009_orders.sql`
- `db/011_profiles.sql`: a profile for each member. A customer sees the name, phone, vehicle and message of their own driver. Run it after `010_clients.sql`
- `db/012_delete_account.sql`: anyone can ask in the app for their account to be deleted, and an administrator carries it out. The sign-in, profile and positions go; sales, orders, payments and boxes stay. Run it after `011_profiles.sql`
- `db/013_coordinator.sql`: the coordinator role, which accepts orders, sees where the trucks are today and the bread each day needs, and never receives an amount of money. Orders from customers wait for an answer from a coordinator or an administrator. Run it after `012_delete_account.sql`
- `db/014_boxes.sql`: the plastic boxes belong to the company. It records boxes bought, lost, found and counted at the depot, those a driver takes and brings back, and says where each one is. Run it after `013_coordinator.sql`
- `db/015_production.sql`: the bakery's day, with batches to bake, extra bags beyond the orders and loads that are ready. Only administrators and coordinators reach it. Run it after `014_boxes.sql`
- `db/016_subscriptions.sql`: what an independent driver owes each month, and if it is paid. Administrators and accountants see everyone, a driver sees their own months, the coordinator sees nothing. Run it after `015_production.sql`
- `db/017_box_price.sql`: the price of an empty box, 5 € until an administrator changes it. It only shows the value of the boxes, to administrators and accountants. Run it after `016_subscriptions.sql`
- `db/018_map.sql`: the map with every driver and every customer is for administrators only. A coordinator and an accountant get no position, a driver gets their own customers. Run it after `017_box_price.sql`
- `db/019_stock.sql`: ingredients, packaging and finished bread. Administrators and coordinators change the stock, accountants read it. Ready batches and loads move the bread by themselves once it has been counted. Run it after `018_map.sql`
- `db/020_catalog.sql`: products beside the bread. Administrators, accountants and coordinators add them, customers order them once they have a price. Coordinators never see or set a price. Run it after `019_stock.sql`
- `db/021_passes.sql`: one subscription per driver, whether it is paid on the site (Stripe), on the App Store or on Google Play. An administrator can switch on a rule that stops new rounds when it is not paid, always after seven days. Off until then. Run it after `020_catalog.sql`
- `db/022_messages.sql`: messages between a customer and the driver who delivers to them. Administrators read every conversation and cannot write. Coordinators and accountants see none. Each message is deleted three months after it is sent. Run it after `021_passes.sql`
- `db/023_message_rules.sql`: what the phone stores ask for in messages. Rules to accept first (the date is kept), a filter of insults and threats (`bread.bad_words`), reports for the administrators, and blocking a conversation. Run it after `022_messages.sql`, each time
- `db/024_remove_account.sql`: the administrator marked as `owner` deletes an account directly in the app. Accounts with sales, rounds or orders behind them keep their name in the reports. Nobody is marked until a line of SQL does it. Run it after `023_message_rules.sql`
- `db/025_cover.sql`: an administrator or a coordinator chooses another driver for a customer on one day. The stand-in sees that customer only for that, the sale counts for whoever delivers, and the customer reads the name. Also the history of orders for administrators, and deleting an order (with its sale) for the owner. Run it after `024_remove_account.sql`
- `db/026_stock_weight.sql`: an optional weight for one piece of each stock item, and the total weight in the app. Run it after `025_cover.sql`
- `db/027_hand.sql`: a delivery by someone without the app, under their name only, which the office finishes. Run it after `026_stock_weight.sql`
- `db/028_vat_number.sql`: the VAT number of a customer, and customers from any country. Run it after `027_hand.sql`
- `db/029_rights.sql`: drivers read their customers and change nothing on them, an administrator sends a driver the customers of someone else, categories for customers and drivers, a description for stock items. Run it after `028_vat_number.sql`
- `db/030_invoices.sql`: delivery notes, invoices and credit notes with numbers without gaps, for administrators and accountants. A document never changes. Run it after `029_rights.sql`
- `db/031_costs.sql`: what the company buys, by hand, from a CSV file or from Sellsy. Run it after `030_invoices.sql`
- `db/032_product_words.sql`: the name and the description of a product in each language, and its photo. Run it after `031_costs.sql`
- `db/033_coordinator_contacts.sql`: the coordinator gets the contact person and the e-mail address of a customer. Run it after `032_product_words.sql`
- `db/034_client_view.sql`: an administrator can look at the app as one customer, without sending anything. Run it after `033_coordinator_contacts.sql`
- `functions/bread-costs`: optional, reads the supplier invoices of Sellsy. Secrets `SELLSY_CLIENT_ID` and `SELLSY_CLIENT_SECRET`, "Verify JWT" off
- `leaflet.js`, `leaflet.css`: Leaflet 1.9.4 (BSD-2-Clause) for the map. Map images come from OpenStreetMap; change `TILES` in `index.html` to use another provider
- `functions/bread-admin`: Supabase Edge Function that creates and manages accounts
- `functions/bread-stripe`: Supabase Edge Function for the payment on the site. Deploy it with JWT verification off, with the secrets `STRIPE_SECRET_KEY` and `STRIPE_WEBHOOK_SECRET`
- `functions/bread-store`: Supabase Edge Function that checks purchases made in the App Store and on Google Play. Deploy it with JWT verification off, with the secret `GOOGLE_PLAY_KEY` for Android

The first office account needs a one-time code whose SHA-256 hash is stored in `bread.setup`.
