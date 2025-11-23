
CREATE TABLE customers (
    customer_id SERIAL PRIMARY KEY,
    name VARCHAR(100),
    balance NUMERIC(12,2)
);

CREATE TABLE products (
    product_id SERIAL PRIMARY KEY,
    name VARCHAR(100),
    stock INT,
    price NUMERIC(10,2)
);

CREATE TABLE orders (
    order_id SERIAL PRIMARY KEY,
    customer_id INT REFERENCES customers(customer_id),
    total_amount NUMERIC(12,2) DEFAULT 0,
    created_at TIMESTAMP DEFAULT NOW(),
    status VARCHAR(20) DEFAULT 'PENDING'
);

CREATE TABLE order_items (
    item_id SERIAL PRIMARY KEY,
    order_id INT REFERENCES orders(order_id),
    product_id INT REFERENCES products(product_id),
    quantity INT,
    subtotal NUMERIC(10,2)
);


INSERT INTO customers (name, balance) VALUES
('Nguyen Van A', 5000000.00), -- customer_id = 1
('Tran Thi B', 3000000.00);   -- customer_id = 2

INSERT INTO products (name, stock, price) VALUES
('Laptop XYZ', 5, 1500000.00), -- product_id = 1
('Mouse Wireless', 10, 300000.00), -- product_id = 2
('Keyboard Co.', 2, 800000.00);    -- product_id = 3

SELECT * FROM customers;
SELECT * FROM products;

CREATE OR REPLACE FUNCTION place_order_full_rollback(
    p_customer_id INT, 
    p_items JSONB -- Dữ liệu sản phẩm đặt hàng
)
RETURNS INT -- order_id
LANGUAGE plpgsql
AS $$
DECLARE
    v_order_id INT;
    v_total_amount NUMERIC(12,2) := 0;
    v_product_id INT;
    v_quantity INT;
    v_stock INT;
    v_price NUMERIC(10,2);
    v_subtotal NUMERIC(12,2);
BEGIN
    -- 0. Kiểm tra số dư và khóa các hàng Products
    FOR v_product_id, v_quantity IN 
        SELECT (value->>'product_id')::INT, (value->>'quantity')::INT
        FROM jsonb_array_elements(p_items)
    LOOP
        -- Khóa hàng để kiểm tra tồn kho chính xác trong giao dịch
        SELECT stock, price INTO v_stock, v_price FROM products WHERE product_id = v_product_id FOR UPDATE;

        -- 1. Kiểm tra tồn kho (File 4, bước b)
        IF v_quantity > v_stock THEN
            RAISE EXCEPTION 'ROLLBACK: Sản phẩm % (ID: %) không đủ tồn kho. Yêu cầu: %, còn lại: %.',
                            (SELECT name FROM products WHERE product_id = v_product_id), v_product_id, v_quantity, v_stock;
        END IF;
    END LOOP;

    -- 2. Tạo đơn hàng mới (File 3, bước 2)
    INSERT INTO orders (customer_id, status)
    VALUES (p_customer_id, 'COMPLETED') 
    RETURNING order_id INTO v_order_id;

    -- 3. Thêm chi tiết, giảm tồn kho, và tính tổng
    FOR v_product_id, v_quantity IN 
        SELECT (value->>'product_id')::INT, (value->>'quantity')::INT
        FROM jsonb_array_elements(p_items)
    LOOP
        SELECT price INTO v_price FROM products WHERE product_id = v_product_id;
        v_subtotal := v_quantity * v_price;
        v_total_amount := v_total_amount + v_subtotal;

        -- Thêm dòng chi tiết (File 3, bước 3)
        INSERT INTO order_items (order_id, product_id, quantity, subtotal)
        VALUES (v_order_id, v_product_id, v_quantity, v_subtotal);

        -- Giảm số lượng tồn kho (File 3, bước 3)
        UPDATE products
        SET stock = stock - v_quantity
        WHERE product_id = v_product_id;
    END LOOP;

    -- 4. Cập nhật total_amount (File 3, bước 4)
    UPDATE orders
    SET total_amount = v_total_amount
    WHERE order_id = v_order_id;
    
    -- 5. Trừ tiền khách hàng (File 3, bước 5)
    UPDATE customers
    SET balance = balance - v_total_amount
    WHERE customer_id = p_customer_id;
    
    RETURN v_order_id;
END;
$$;

BEGIN;
    SELECT place_order_full_rollback(
        1, -- customer_id
        '[{"product_id": 1, "quantity": 2}, {"product_id": 2, "quantity": 1}]'
    );
COMMIT; 

-- Kiểm tra kết quả
SELECT name, stock FROM products WHERE product_id IN (1, 2);
SELECT name, balance FROM customers WHERE customer_id = 1;