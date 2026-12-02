-- Seed data for bench/checkout-bench.sh. :customers and :products are set by the script.
INSERT INTO categories (id, name) VALUES ('cat1', 'Bench');
INSERT INTO users (id, username, password, email, role) VALUES ('s1', 'bench-seller', 'x', 's1@bench.test', 'seller');
INSERT INTO sellers (id, name, status) VALUES ('s1', 'Bench Seller', 'approved');
INSERT INTO users (id, username, password, email, role)
  SELECT 'c' || g, 'bench-c' || g, 'x', 'c' || g || '@bench.test', 'customer' FROM generate_series(1, :customers) g;
INSERT INTO customers (id, name) SELECT 'c' || g, 'Customer ' || g FROM generate_series(1, :customers) g;
-- Plenty of stock for the throughput test, and one scarce product for the race.
INSERT INTO products (id, name, price, stock, category_id, seller_id)
  SELECT 'p' || g, 'Product ' || g, 10 + g % 90, 1000000, 'cat1', 's1' FROM generate_series(1, :products) g;
INSERT INTO products (id, name, price, stock, category_id, seller_id)
  VALUES ('hot', 'Scarce product', 99, :scarce, 'cat1', 's1');
