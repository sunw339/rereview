package com.example.shop.order;

import com.example.shop.common.NotFoundException;
import com.example.shop.customer.Customer;
import com.example.shop.customer.CustomerRepository;
import com.example.shop.order.OrderDtos.Line;
import com.example.shop.order.OrderDtos.OrderResponse;
import com.example.shop.order.OrderDtos.PlaceOrderRequest;
import com.example.shop.product.Product;
import com.example.shop.product.ProductRepository;
import java.util.List;
import java.util.Map;
import java.util.function.Function;
import java.util.stream.Collectors;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

@Service
@Transactional(readOnly = true)
public class OrderService {

    private final OrderRepository orderRepository;
    private final CustomerRepository customerRepository;
    private final ProductRepository productRepository;

    public OrderService(OrderRepository orderRepository,
                        CustomerRepository customerRepository,
                        ProductRepository productRepository) {
        this.orderRepository = orderRepository;
        this.customerRepository = customerRepository;
        this.productRepository = productRepository;
    }

    @Transactional
    public OrderResponse placeOrder(PlaceOrderRequest request) {
        Customer customer = customerRepository.findById(request.customerId())
                .orElseThrow(() -> new NotFoundException("customer", request.customerId()));

        List<Long> productIds = request.lines().stream().map(Line::productId).toList();
        Map<Long, Product> products = productRepository.findAllById(productIds).stream()
                .collect(Collectors.toMap(Product::getId, Function.identity()));

        Order order = new Order(customer);
        for (Line line : request.lines()) {
            Product product = products.get(line.productId());
            if (product == null) {
                throw new NotFoundException("product", line.productId());
            }
            order.addItem(product, line.quantity());
        }
        return OrderResponse.from(orderRepository.save(order));
    }

    public List<OrderResponse> ordersOf(Long customerId) {
        return orderRepository.findWithItemsByCustomerId(customerId).stream()
                .map(OrderResponse::from)
                .toList();
    }
}
