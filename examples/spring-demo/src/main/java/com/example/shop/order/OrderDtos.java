package com.example.shop.order;

import jakarta.validation.Valid;
import jakarta.validation.constraints.NotEmpty;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Positive;
import java.math.BigDecimal;
import java.util.List;

public final class OrderDtos {

    private OrderDtos() {
    }

    public record PlaceOrderRequest(@NotNull Long customerId, @NotEmpty List<@Valid Line> lines) {
    }

    public record Line(@NotNull Long productId, @Positive int quantity) {
    }

    public record OrderResponse(Long id, String status, BigDecimal total, List<LineResponse> lines) {

        static OrderResponse from(Order order) {
            List<LineResponse> lines = order.getItems().stream()
                    .map(i -> new LineResponse(i.getProduct().getName(), i.getQuantity(), i.lineTotal()))
                    .toList();
            return new OrderResponse(order.getId(), order.getStatus().name(), order.total(), lines);
        }
    }

    public record LineResponse(String product, int quantity, BigDecimal lineTotal) {
    }
}
