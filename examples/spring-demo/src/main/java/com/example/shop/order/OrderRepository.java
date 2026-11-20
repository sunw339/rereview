package com.example.shop.order;

import java.util.List;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;

public interface OrderRepository extends JpaRepository<Order, Long> {

    @Query("""
            select distinct o from Order o
            join fetch o.items i
            join fetch i.product
            where o.customer.id = :customerId
            order by o.createdAt desc
            """)
    List<Order> findWithItemsByCustomerId(@Param("customerId") Long customerId);
}
