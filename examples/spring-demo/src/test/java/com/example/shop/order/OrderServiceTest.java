package com.example.shop.order;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import com.example.shop.common.NotFoundException;
import com.example.shop.customer.Customer;
import com.example.shop.customer.CustomerRepository;
import com.example.shop.order.OrderDtos.Line;
import com.example.shop.order.OrderDtos.OrderResponse;
import com.example.shop.order.OrderDtos.PlaceOrderRequest;
import com.example.shop.product.Product;
import com.example.shop.product.ProductRepository;
import jakarta.persistence.EntityManagerFactory;
import java.math.BigDecimal;
import java.util.List;
import org.hibernate.SessionFactory;
import org.hibernate.stat.Statistics;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;

@SpringBootTest
class OrderServiceTest {

    @Autowired
    OrderService orderService;
    @Autowired
    OrderRepository orderRepository;
    @Autowired
    CustomerRepository customerRepository;
    @Autowired
    ProductRepository productRepository;
    @Autowired
    EntityManagerFactory entityManagerFactory;

    Customer customer;
    Product pen;
    Product book;

    @BeforeEach
    void setUp() {
        orderRepository.deleteAll();
        customer = customerRepository.save(new Customer("Kim", "kim@example.com"));
        pen = productRepository.save(new Product("pen", new BigDecimal("1.50")));
        book = productRepository.save(new Product("book", new BigDecimal("12.00")));
    }

    @Test
    void placeOrderComputesTotal() {
        OrderResponse response = orderService.placeOrder(new PlaceOrderRequest(customer.getId(),
                List.of(new Line(pen.getId(), 2), new Line(book.getId(), 1))));

        assertThat(response.total()).isEqualByComparingTo("15.00");
        assertThat(response.lines()).hasSize(2);
    }

    @Test
    void placeOrderRejectsUnknownProduct() {
        assertThatThrownBy(() -> orderService.placeOrder(new PlaceOrderRequest(customer.getId(),
                List.of(new Line(-1L, 1)))))
                .isInstanceOf(NotFoundException.class);
    }

    @Test
    void ordersOfLoadsItemsInOneQuery() {
        for (int i = 0; i < 5; i++) {
            orderService.placeOrder(new PlaceOrderRequest(customer.getId(), List.of(new Line(pen.getId(), 1))));
        }
        Statistics stats = entityManagerFactory.unwrap(SessionFactory.class).getStatistics();
        stats.clear();

        List<OrderResponse> orders = orderService.ordersOf(customer.getId());

        assertThat(orders).hasSize(5);
        assertThat(stats.getPrepareStatementCount()).isEqualTo(1);
    }
}
