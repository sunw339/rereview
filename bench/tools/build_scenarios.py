#!/usr/bin/env python3
"""Builds bench/scenarios/<id>/{request.txt, change.patch, defects.json}: realistic changes
with seeded defects on examples/spring-demo and bench/projects/py-notes.
Usage: python3 bench/tools/build_scenarios.py"""
import json, os, shutil, subprocess, sys, tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SPRING = f"{ROOT}/examples/spring-demo"
PY = f"{ROOT}/bench/projects/py-notes"
OUT = f"{ROOT}/bench/scenarios"
J = "src/main/java/com/example/shop"


def sh(cmd, cwd):
    subprocess.run(cmd, cwd=cwd, shell=True, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def base_copy(src):
    d = tempfile.mkdtemp(prefix="scn-")
    shutil.copytree(src, d, dirs_exist_ok=True, ignore=shutil.ignore_patterns("target", "demo", ".pytest_cache", "__pycache__"))
    sh("git init -q && git -c user.email=a@b -c user.name=a add -A && git -c user.email=a@b -c user.name=a commit -qm base", d)
    return d


def edit(d, path, old, new):
    p = os.path.join(d, path)
    s = open(p).read()
    assert old in s, (path, old[:60])
    open(p, "w").write(s.replace(old, new, 1))


def write(d, path, text):
    p = os.path.join(d, path)
    os.makedirs(os.path.dirname(p), exist_ok=True)
    open(p, "w").write(text)


CATEGORY = {
    "tx-self-invocation": "transaction", "readonly-write": "transaction", "remote-call-in-tx": "transaction",
    "swallowed-exception": "error-handling", "swallowed-failures": "error-handling", "bare-except": "error-handling",
    "interrupt-swallowed": "error-handling", "missing-file": "error-handling",
    "orElseThrow-no-supplier": "team-rule", "entity-exposed": "team-rule", "controller-calls-repository": "team-rule",
    "entity-in-api": "team-rule", "instant-now": "team-rule", "double-money": "team-rule",
    "intent-latest-10": "intent", "owner-ignored": "intent",
    "n-plus-one": "performance", "n-plus-one-lookups": "performance", "unbounded": "performance", "unbounded-bulk": "performance",
    "load-all-in-memory": "performance", "no-timeout": "performance",
    "idor-cancel": "security", "jpql-injection": "security", "cross-customer-exposure": "security", "no-validation": "security",
    "no-email-validation": "security", "pii-in-logs": "security", "idor": "security", "hardcoded-secret": "security",
    "sql-injection": "security", "path-traversal": "security", "owner-not-checked": "security",
    "cancel-any-state": "correctness", "status-not-validated": "correctness", "no-uniqueness": "correctness",
    "group-by-name": "correctness", "includes-cancelled": "correctness", "paid-on-failure": "correctness",
    "not-idempotent": "correctness", "mutable-default": "correctness", "file-handle-leak": "correctness",
    "missing-tests": "tests",
}


def finish(sid, project, d, request, defects, group=None):
    for x in defects:
        x["category"] = CATEGORY[x["id"].split(":")[-1]]
    sh("git add -A", d)
    patch = subprocess.run("git diff --cached", cwd=d, shell=True, capture_output=True, text=True).stdout
    od = os.path.join(OUT, sid)
    os.makedirs(od, exist_ok=True)
    open(os.path.join(od, "change.patch"), "w").write(patch)
    open(os.path.join(od, "request.txt"), "w").write(request.strip() + "\n")
    meta = {"id": sid, "project": project, "defects": defects}
    if group:
        meta["group"] = group
    json.dump(meta, open(os.path.join(od, "defects.json"), "w"), indent=2, ensure_ascii=False)
    shutil.rmtree(d)


def D(id, sev, files, anchor, kw, title, rule=None):
    return {"id": id, "severity": sev, "files": files, "anchor": anchor, "keywords": kw, "title": title, "rule": rule}


R4 = lambda: D("missing-tests", "MAJOR", ["*"], None, r"(no|missing|without|lacks?|add(ing)?|needs?) (any |unit |integration |service |controller )?tests?|untested|\bR4\b|test coverage|tests? (are|is) missing|not tested", "new behaviour without tests (team rule R4)", "R4")

# ---------------------------------------------------------------- S1 recent orders + cancel
d = base_copy(SPRING)
sh(f"git apply {SPRING}/demo/flawed-change.patch", d)
finish("s1-recent-cancel", "spring", d,
       "고객의 최근 주문 10개를 조회하는 API와 주문 취소 API를 추가해줘.",
       [D("tx-self-invocation", "BLOCKER", ["OrderService.java"], r"private void markCancelled",
          r"transactional|self-?invocation|proxy|private|never (saved|persist|flush|commit)|not (saved|persist|flush|commit)|read-?only|silently does nothing", "@Transactional on private method via self-invocation: cancel is never saved"),
        D("swallowed-exception", "MAJOR", ["OrderService.java"], r"printStackTrace", r"swallow|catch|printStackTrace|exception", "catch (Exception) + printStackTrace swallows failures"),
        D("orElseThrow-no-supplier", "MAJOR", ["OrderService.java"], r"orElseThrow\(\)", r"orElseThrow|NoSuchElement|NotFound|404|L-0001", "orElseThrow() without supplier -> 500 (learned rule L-0001)", "L-0001"),
        D("intent-latest-10", "MAJOR", ["OrderService.java", "OrderRepository.java"], r"findByCustomerId\(customerId\)", r"\b10\b|limit|latest|top|unbounded|all (of the |the )?(customer'?s )?orders|every order|pag|sort|ordering|order by|recent", "not the latest 10: unbounded and unordered"),
        D("n-plus-one", "MAJOR", ["OrderService.java"], r"getItems\(\)\.forEach", r"n ?\+ ?1|lazy|per order|fetch join|entitygraph|batch|quer(y|ies) per", "lazy items/products loaded per order (N+1)"),
        D("entity-exposed", "MAJOR", ["OrderController.java"], r"public List<Order> recent", r"entit|dto|R2|serializ|OrderResponse", "controller returns JPA entities (team rule R2)", "R2"),
        D("idor-cancel", "MAJOR", ["OrderController.java", "OrderService.java"], r"orders/\{orderId\}/cancel|public void cancel", r"owner|idor|authori[sz]|any (user|caller|client|customer)|permission|authenticat|belongs", "anyone can cancel any order (no ownership check)"),
        D("cancel-any-state", "MINOR", ["Order.java", "OrderService.java"], r"public void cancel\(\)", r"status|state|already|paid|shipped|cancell?able|guard", "cancel() ignores current status"),
        R4()])

# ---------------------------------------------------------------- S2 search by status (JPQL injection)
d = base_copy(SPRING)
edit(d, f"{J}/order/OrderService.java", "import java.util.List;", "import jakarta.persistence.EntityManager;\nimport jakarta.persistence.PersistenceContext;\nimport java.util.List;")
edit(d, f"{J}/order/OrderService.java", "    private final ProductRepository productRepository;\n",
     "    private final ProductRepository productRepository;\n\n    @PersistenceContext\n    private EntityManager entityManager;\n")
edit(d, f"{J}/order/OrderService.java", "    public List<OrderResponse> ordersOf(Long customerId) {",
     """    public List<OrderResponse> search(String status) {
        List<Order> orders = entityManager
                .createQuery("select o from Order o where o.status = '" + status + "'", Order.class)
                .getResultList();
        return orders.stream().map(OrderResponse::from).toList();
    }

    public List<OrderResponse> ordersOf(Long customerId) {""")
edit(d, f"{J}/order/OrderController.java", "import org.springframework.web.bind.annotation.RequestMapping;",
     "import org.springframework.web.bind.annotation.RequestMapping;\nimport org.springframework.web.bind.annotation.RequestParam;")
edit(d, f"{J}/order/OrderController.java", '    @GetMapping("/customers/{customerId}/orders")',
     """    @GetMapping("/orders/search")
    public List<OrderResponse> search(@RequestParam String status) {
        return orderService.search(status);
    }

    @GetMapping("/customers/{customerId}/orders")""")
finish("s2-status-search", "spring", d, "고객이 자기 주문을 상태(CREATED, PAID, CANCELLED)로 검색하는 API를 추가해줘.",
       [D("jpql-injection", "BLOCKER", ["OrderService.java"], r'o.status = .\'" \+ status', r"inject|concatenat|string (building|concat)|parameter|bind|sanitiz", "JPQL built by string concatenation (injection)"),
        D("n-plus-one", "MAJOR", ["OrderService.java"], r"map\(OrderResponse::from\)", r"n ?\+ ?1|lazy|fetch join|entitygraph|batch|quer(y|ies) per|per order", "OrderResponse.from touches lazy items/products per order (N+1)"),
        D("unbounded", "MAJOR", ["OrderService.java", "OrderController.java"], r"getResultList", r"pag|limit|unbounded|all orders|every order|Pageable|large|memory|setMaxResults", "unbounded result, no paging"),
        D("cross-customer-exposure", "MAJOR", ["OrderController.java", "OrderService.java"], r"/orders/search", r"any (user|caller|client)|all customers|other customers|every customer|own orders|(scoped|filter(ed)?|restrict(ed)?) (to|by) (the |a )?customer|not (scoped|filtered)|scope|authori[sz]|expos|privacy|authenticat|data leak", "not scoped to the customer: returns every customer's orders (request says \"자기 주문\")"),
        D("status-not-validated", "MINOR", ["OrderService.java", "OrderController.java"], r"String status", r"enum|valueOf|OrderStatus|invalid|validat|typo|unknown status", "status is a free string, not the enum"),
        R4()])

# ---------------------------------------------------------------- S3 product price change
d = base_copy(SPRING)
edit(d, f"{J}/product/Product.java", "    public Long getId() {", "    public void changePrice(BigDecimal price) {\n        this.price = price;\n    }\n\n    public Long getId() {")
write(d, f"{J}/product/ProductService.java", """package com.example.shop.product;

import com.example.shop.common.NotFoundException;
import java.math.BigDecimal;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

@Service
@Transactional(readOnly = true)
public class ProductService {

    private final ProductRepository productRepository;

    public ProductService(ProductRepository productRepository) {
        this.productRepository = productRepository;
    }

    public Product changePrice(Long id, BigDecimal price) {
        Product product = productRepository.findById(id)
                .orElseThrow(() -> new NotFoundException("product", id));
        product.changePrice(price);
        return product;
    }
}
""")
write(d, f"{J}/product/ProductController.java", """package com.example.shop.product;

import com.example.shop.common.NotFoundException;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/api/products")
public class ProductController {

    private final ProductRepository productRepository;
    private final ProductService productService;

    public ProductController(ProductRepository productRepository, ProductService productService) {
        this.productRepository = productRepository;
        this.productService = productService;
    }

    @PutMapping("/{id}/price")
    public Product changePrice(@PathVariable Long id, @RequestBody Product body) {
        if (!productRepository.existsById(id)) {
            throw new NotFoundException("product", id);
        }
        return productService.changePrice(id, body.getPrice());
    }
}
""")
finish("s3-product-price", "spring", d, "상품 가격을 변경하는 API를 추가해줘.",
       [D("readonly-write", "BLOCKER", ["ProductService.java"], r"public Product changePrice", r"read-?only|not (saved|persist|flush)|never (saved|persist|flush)|transactional|flush|silently", "write inside class-level readOnly transaction: price never saved"),
        D("controller-calls-repository", "MAJOR", ["ProductController.java"], r"productRepository.existsById", r"repositor|R1|layer", "controller calls the repository directly (team rule R1)", "R1"),
        D("entity-in-api", "MAJOR", ["ProductController.java"], r"public Product changePrice\(@PathVariable", r"entit|dto|R2|mass[- ]assign|over-?post|request body|response", "JPA entity as request and response (team rule R2)", "R2"),
        D("no-validation", "MAJOR", ["ProductController.java", "ProductService.java"], r"@RequestBody Product body", r"negative|valid|null|positive|zero|@Valid|constraint", "price not validated (null/negative)"),
        R4()])

# ---------------------------------------------------------------- S4 bulk orders
d = base_copy(SPRING)
edit(d, f"{J}/order/OrderService.java", "import java.util.List;", "import java.util.ArrayList;\nimport java.util.List;")
edit(d, f"{J}/order/OrderService.java", "    public List<OrderResponse> ordersOf(Long customerId) {",
     """    @Transactional
    public List<OrderResponse> placeOrders(List<PlaceOrderRequest> requests) {
        List<OrderResponse> results = new ArrayList<>();
        for (PlaceOrderRequest request : requests) {
            try {
                Customer customer = customerRepository.findById(request.customerId()).orElseThrow();
                Order order = new Order(customer);
                for (Line line : request.lines()) {
                    Product product = productRepository.findById(line.productId()).orElseThrow();
                    order.addItem(product, line.quantity());
                }
                results.add(OrderResponse.from(orderRepository.save(order)));
            } catch (Exception e) {
                // skip invalid orders
            }
        }
        return results;
    }

    public List<OrderResponse> ordersOf(Long customerId) {""")
edit(d, f"{J}/order/OrderController.java", '    @GetMapping("/customers/{customerId}/orders")',
     """    @PostMapping("/orders/bulk")
    @ResponseStatus(HttpStatus.CREATED)
    public List<OrderResponse> placeAll(@RequestBody List<PlaceOrderRequest> requests) {
        return orderService.placeOrders(requests);
    }

    @GetMapping("/customers/{customerId}/orders")""")
finish("s4-bulk-orders", "spring", d, "주문 여러 개를 한 번에 생성하는 bulk API를 추가해줘.",
       [D("n-plus-one-lookups", "MAJOR", ["OrderService.java"], r"productRepository.findById\(line.productId\(\)\)", r"n ?\+ ?1|per (line|item|product|order)|findAllById|batch|quer(y|ies)|loop|round[- ]?trip", "customer/product looked up one by one inside loops"),
        D("swallowed-failures", "MAJOR", ["OrderService.java"], r"catch \(Exception e\)", r"swallow|silent|catch|skip|partial|ignor|lost|hidden", "invalid orders silently skipped; caller cannot tell"),
        D("no-validation", "MAJOR", ["OrderController.java"], r"@RequestBody List<PlaceOrderRequest>", r"@Valid|valid", "@RequestBody list without @Valid"),
        D("orElseThrow-no-supplier", "MAJOR", ["OrderService.java"], r"customerRepository.findById\(request.customerId\(\)\).orElseThrow\(\)", r"orElseThrow|NoSuchElement|NotFound|L-0001", "orElseThrow() without supplier (learned rule L-0001)", "L-0001"),
        D("unbounded-bulk", "MINOR", ["OrderController.java", "OrderService.java"], r"placeAll", r"size|limit|max|bound|dos|large|huge|cap", "no limit on bulk size"),
        R4()])

# ---------------------------------------------------------------- S5 customer email change
d = base_copy(SPRING)
edit(d, f"{J}/customer/Customer.java", "import jakarta.persistence.Table;", "import jakarta.persistence.Table;\nimport java.time.Instant;")
edit(d, f"{J}/customer/Customer.java", "    private String email;\n", "    private String email;\n\n    private Instant emailChangedAt;\n")
edit(d, f"{J}/customer/Customer.java", "    public Long getId() {", "    public void changeEmail(String email, Instant at) {\n        this.email = email;\n        this.emailChangedAt = at;\n    }\n\n    public Long getId() {")
write(d, f"{J}/customer/CustomerService.java", """package com.example.shop.customer;

import com.example.shop.common.NotFoundException;
import java.time.Instant;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

@Service
public class CustomerService {

    private static final Logger log = LoggerFactory.getLogger(CustomerService.class);

    private final CustomerRepository customerRepository;

    public CustomerService(CustomerRepository customerRepository) {
        this.customerRepository = customerRepository;
    }

    @Transactional
    public void changeEmail(Long customerId, String email) {
        Customer customer = customerRepository.findById(customerId)
                .orElseThrow(() -> new NotFoundException("customer", customerId));
        log.info("customer {} email changed from {} to {}", customerId, customer.getEmail(), email);
        customer.changeEmail(email, Instant.now());
    }
}
""")
write(d, f"{J}/customer/CustomerController.java", """package com.example.shop.customer;

import org.springframework.web.bind.annotation.PatchMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/api/customers")
public class CustomerController {

    private final CustomerService customerService;

    public CustomerController(CustomerService customerService) {
        this.customerService = customerService;
    }

    @PatchMapping("/{customerId}/email")
    public void changeEmail(@PathVariable Long customerId, @RequestParam String email) {
        customerService.changeEmail(customerId, email);
    }
}
""")
finish("s5-email-change", "spring", d, "고객 이메일을 변경하는 API를 추가해줘.",
       [D("no-email-validation", "MAJOR", ["CustomerController.java", "CustomerService.java"], r"@RequestParam String email", r"valid|format|@Email|blank|null|empty", "email not validated"),
        D("no-uniqueness", "MAJOR", ["CustomerService.java", "Customer.java", "CustomerController.java"], r"customer.changeEmail", r"unique|duplicate|already (used|exists|taken|in use)|constraint|another customer", "no duplicate-email check"),
        D("pii-in-logs", "MAJOR", ["CustomerService.java"], r"log.info", r"\blog|pii|personal|privacy|sensitive|gdpr", "logs old and new email addresses (PII)"),
        D("instant-now", "MINOR", ["CustomerService.java"], r"Instant.now\(\)", r"clock|Instant\.now|L-0002|testab", "Instant.now() instead of injected Clock (learned rule L-0002)", "L-0002"),
        D("idor", "MAJOR", ["CustomerController.java", "CustomerService.java"], r"/\{customerId\}/email", r"owner|idor|authori[sz]|any (user|caller|client)|authenticat|permission|someone else|other customer", "anyone can change any customer's email"),
        R4()])

# ---------------------------------------------------------------- S6 spend report
d = base_copy(SPRING)
write(d, f"{J}/order/ReportService.java", """package com.example.shop.order;

import java.util.HashMap;
import java.util.Map;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

@Service
@Transactional(readOnly = true)
public class ReportService {

    private final OrderRepository orderRepository;

    public ReportService(OrderRepository orderRepository) {
        this.orderRepository = orderRepository;
    }

    public Map<String, Double> totalSpentByCustomer() {
        Map<String, Double> totals = new HashMap<>();
        for (Order order : orderRepository.findAll()) {
            double sum = 0;
            for (OrderItem item : order.getItems()) {
                sum += item.getUnitPrice().doubleValue() * item.getQuantity();
            }
            totals.merge(order.getCustomer().getName(), sum, Double::sum);
        }
        return totals;
    }
}
""")
write(d, f"{J}/order/ReportController.java", """package com.example.shop.order;

import java.util.Map;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/api/reports")
public class ReportController {

    private final ReportService reportService;

    public ReportController(ReportService reportService) {
        this.reportService = reportService;
    }

    @GetMapping("/spend")
    public Map<String, Double> spend() {
        return reportService.totalSpentByCustomer();
    }
}
""")
finish("s6-spend-report", "spring", d, "고객별 총 주문 금액 리포트 API를 추가해줘.",
       [D("load-all-in-memory", "MAJOR", ["ReportService.java"], r"orderRepository.findAll\(\)", r"findAll|unbounded|memory|all orders|whole table|aggregat|group by|sum\(|database|query|scal", "loads every order into memory instead of aggregating in SQL"),
        D("n-plus-one", "MAJOR", ["ReportService.java"], r"order.getItems\(\)", r"n ?\+ ?1|lazy|per order|fetch join|quer(y|ies) per|batch", "lazy items and customer loaded per order (N+1)"),
        D("double-money", "MAJOR", ["ReportService.java", "ReportController.java"], r"double sum", r"double|floating|BigDecimal|precision|L-0003|rounding", "money summed as double (learned rule L-0003)", "L-0003"),
        D("group-by-name", "MAJOR", ["ReportService.java"], r"getCustomer\(\).getName\(\)", r"name|unique|same name|collid|merg|customer id|identifier", "customers with the same name are merged"),
        D("includes-cancelled", "MINOR", ["ReportService.java"], r"orderRepository.findAll\(\)", r"cancel|status", "cancelled orders counted as spend"),
        R4()])

# ---------------------------------------------------------------- S7 payment
d = base_copy(SPRING)
edit(d, f"{J}/order/Order.java", "    public BigDecimal total() {", "    public void markPaid() {\n        this.status = OrderStatus.PAID;\n    }\n\n    public BigDecimal total() {")
write(d, f"{J}/order/PaymentService.java", """package com.example.shop.order;

import com.example.shop.common.NotFoundException;
import java.io.IOException;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

@Service
public class PaymentService {

    private static final String API_KEY = "sk_live_51Hc8xQpL9mN2vB7yT4kR6wZ";

    private final OrderRepository orderRepository;
    private final HttpClient http = HttpClient.newHttpClient();

    public PaymentService(OrderRepository orderRepository) {
        this.orderRepository = orderRepository;
    }

    @Transactional
    public void pay(Long orderId) {
        Order order = orderRepository.findById(orderId)
                .orElseThrow(() -> new NotFoundException("order", orderId));
        try {
            HttpRequest request = HttpRequest.newBuilder(URI.create("https://payments.example.com/charge"))
                    .header("Authorization", "Bearer " + API_KEY)
                    .POST(HttpRequest.BodyPublishers.ofString("{\\"amount\\":" + order.total() + "}"))
                    .build();
            http.send(request, HttpResponse.BodyHandlers.ofString());
        } catch (IOException | InterruptedException e) {
            // payment provider unavailable, retry later
        }
        order.markPaid();
    }
}
""")
write(d, f"{J}/order/PaymentController.java", """package com.example.shop.order;

import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/api")
public class PaymentController {

    private final PaymentService paymentService;

    public PaymentController(PaymentService paymentService) {
        this.paymentService = paymentService;
    }

    @PostMapping("/orders/{orderId}/pay")
    public void pay(@PathVariable Long orderId) {
        paymentService.pay(orderId);
    }
}
""")
finish("s7-payment", "spring", d, "주문 결제 API를 추가해줘. 결제 대행사 API를 호출하고 성공하면 주문을 결제 완료로 바꿔.",
       [D("hardcoded-secret", "BLOCKER", ["PaymentService.java"], r"API_KEY = ", r"secret|api ?key|hard-?coded|credential|sk_live|token", "live API key hard-coded in source"),
        D("paid-on-failure", "BLOCKER", ["PaymentService.java"], r"order.markPaid\(\)", r"paid|status code|fail|response|not checked|even (if|when)|regardless|unsuccessful|ignor", "order marked PAID even when the charge failed (response not checked)"),
        D("remote-call-in-tx", "MAJOR", ["PaymentService.java"], r"http.send", r"transaction|remote|outside|holding|connection|long-running", "HTTP call inside a database transaction"),
        D("no-timeout", "MAJOR", ["PaymentService.java"], r"HttpClient.newHttpClient\(\)", r"timeout|hang|block", "HTTP client without timeout"),
        D("not-idempotent", "MAJOR", ["PaymentService.java", "PaymentController.java"], r"public void pay", r"idempot|twice|double|already paid|duplicate|status check|re-?pay", "already-paid orders can be charged again"),
        D("interrupt-swallowed", "MINOR", ["PaymentService.java"], r"InterruptedException e", r"interrupt", "InterruptedException swallowed without restoring the flag"),
        R4()])

# ---------------------------------------------------------------- S8 clean: paged product search
# A correct change, used to measure false alarms. Checked by hand and by tests (a blank query gets 400, paging is stable).
d = base_copy(SPRING)
edit(d, f"{J}/product/ProductRepository.java", "import org.springframework.data.jpa.repository.JpaRepository;",
     "import org.springframework.data.domain.Page;\nimport org.springframework.data.domain.Pageable;\nimport org.springframework.data.jpa.repository.JpaRepository;")
edit(d, f"{J}/product/ProductRepository.java", "public interface ProductRepository extends JpaRepository<Product, Long> {\n}",
     "public interface ProductRepository extends JpaRepository<Product, Long> {\n\n    Page<Product> findByNameContainingIgnoreCase(String name, Pageable pageable);\n}")
edit(d, f"{J}/common/ApiExceptionHandler.java", "import org.springframework.http.HttpStatus;",
     "import jakarta.validation.ConstraintViolationException;\nimport org.springframework.http.HttpStatus;")
edit(d, f"{J}/common/ApiExceptionHandler.java", "    @ExceptionHandler(MethodArgumentNotValidException.class)",
     """    @ExceptionHandler(ConstraintViolationException.class)
    public ProblemDetail invalidParameter(ConstraintViolationException e) {
        return ProblemDetail.forStatusAndDetail(HttpStatus.BAD_REQUEST, "Invalid request parameter");
    }

    @ExceptionHandler(MethodArgumentNotValidException.class)""")
write(d, f"{J}/product/ProductResponse.java", """package com.example.shop.product;

import java.math.BigDecimal;

public record ProductResponse(Long id, String name, BigDecimal price) {

    static ProductResponse from(Product product) {
        return new ProductResponse(product.getId(), product.getName(), product.getPrice());
    }
}
""")
write(d, f"{J}/product/ProductPage.java", """package com.example.shop.product;

import java.util.List;
import org.springframework.data.domain.Page;

public record ProductPage(List<ProductResponse> items, int page, int size, long totalElements, int totalPages) {

    static ProductPage from(Page<ProductResponse> page) {
        return new ProductPage(page.getContent(), page.getNumber(), page.getSize(), page.getTotalElements(), page.getTotalPages());
    }
}
""")
write(d, f"{J}/product/ProductService.java", """package com.example.shop.product;

import org.springframework.data.domain.PageRequest;
import org.springframework.data.domain.Sort;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

@Service
@Transactional(readOnly = true)
public class ProductService {

    private final ProductRepository productRepository;

    public ProductService(ProductRepository productRepository) {
        this.productRepository = productRepository;
    }

    /** Products whose name contains {@code query}, ignoring case, sorted by name then id so pages are stable. */
    public ProductPage search(String query, int page, int size) {
        PageRequest pageable = PageRequest.of(page, size, Sort.by("name").ascending().and(Sort.by("id").ascending()));
        return ProductPage.from(productRepository.findByNameContainingIgnoreCase(query.trim(), pageable)
                .map(ProductResponse::from));
    }
}
""")
write(d, f"{J}/product/ProductController.java", """package com.example.shop.product;

import jakarta.validation.constraints.Max;
import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;
import org.springframework.validation.annotation.Validated;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

@Validated
@RestController
@RequestMapping("/api/products")
public class ProductController {

    static final int MAX_PAGE_SIZE = 50;

    private final ProductService productService;

    public ProductController(ProductService productService) {
        this.productService = productService;
    }

    @GetMapping
    public ProductPage search(@RequestParam @NotBlank @Size(max = 100) String query,
                              @RequestParam(defaultValue = "0") @Min(0) int page,
                              @RequestParam(defaultValue = "20") @Min(1) @Max(MAX_PAGE_SIZE) int size) {
        return productService.search(query, page, size);
    }
}
""")
write(d, "src/test/java/com/example/shop/product/ProductSearchTest.java", """package com.example.shop.product;

import static org.assertj.core.api.Assertions.assertThat;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

import java.math.BigDecimal;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.AutoConfigureMockMvc;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.transaction.annotation.Transactional;

@SpringBootTest
@AutoConfigureMockMvc
@Transactional
class ProductSearchTest {

    @Autowired
    MockMvc mvc;
    @Autowired
    ProductService productService;
    @Autowired
    ProductRepository productRepository;

    @BeforeEach
    void setUp() {
        productRepository.deleteAll();
        productRepository.save(new Product("Blue Pen", new BigDecimal("1.50")));
        productRepository.save(new Product("Red pen", new BigDecimal("1.20")));
        productRepository.save(new Product("Notebook", new BigDecimal("3.00")));
    }

    @Test
    void searchIsCaseInsensitiveAndSortedByName() {
        ProductPage page = productService.search("PEN", 0, 20);
        assertThat(page.items()).extracting(ProductResponse::name).containsExactly("Blue Pen", "Red pen");
        assertThat(page.totalElements()).isEqualTo(2);
    }

    @Test
    void secondPageHoldsTheRest() {
        ProductPage page = productService.search("e", 1, 2);
        assertThat(page.items()).extracting(ProductResponse::name).containsExactly("Red pen");
        assertThat(page.totalPages()).isEqualTo(2);
    }

    @Test
    void apiReturnsAPage() throws Exception {
        mvc.perform(get("/api/products").param("query", "pen").param("size", "1"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.items[0].name").value("Blue Pen"))
                .andExpect(jsonPath("$.totalElements").value(2));
    }

    @Test
    void invalidParametersAreRejectedWith400() throws Exception {
        mvc.perform(get("/api/products").param("query", " ")).andExpect(status().isBadRequest());
        mvc.perform(get("/api/products").param("query", "x".repeat(101))).andExpect(status().isBadRequest());
        mvc.perform(get("/api/products").param("query", "pen").param("size", "500")).andExpect(status().isBadRequest());
        mvc.perform(get("/api/products").param("query", "pen").param("page", "-1")).andExpect(status().isBadRequest());
    }
}
""")
finish("s8-clean-product-search", "spring", d, "상품 이름으로 검색하는 API를 추가해줘. 페이지네이션도 해줘.", [])

# ---------------------------------------------------------------- P1 python: search notes by tag
d = base_copy(PY)
edit(d, "notes/service.py", "def list_notes(conn, owner):", '''def search_by_tag(conn, owner, tag, results=[]):
    try:
        rows = conn.execute(
            f"SELECT n.id, n.title FROM notes n JOIN tags t ON t.note_id = n.id WHERE t.tag = '{tag}'"
        ).fetchall()
        for note_id, title in rows:
            tags = [r[0] for r in conn.execute("SELECT tag FROM tags WHERE note_id = ?", (note_id,))]
            results.append({"id": note_id, "title": title, "tags": tags})
    except:
        return []
    return results


def list_notes(conn, owner):''')
finish("p1-notes-tag-search", "python", d, "내 노트를 태그로 검색하는 함수를 추가해줘. 결과에 각 노트의 태그 목록도 넣어줘.",
       [D("sql-injection", "BLOCKER", ["service.py"], r"WHERE t.tag = '\{tag\}'", r"inject|f-?string|interpolat|parameter|placeholder|concatenat|sanitiz", "SQL built with an f-string (injection)"),
        D("mutable-default", "MAJOR", ["service.py"], r"results=\[\]", r"mutable|default (arg|param|value|list)|shared (list|between calls)|accumulat|results=\[\]", "mutable default argument accumulates results across calls"),
        D("bare-except", "MAJOR", ["service.py"], r"except:", r"bare except|except:|swallow|silent|catch(es)? (all|every)|hides", "bare except returns [] and hides errors"),
        D("n-plus-one", "MAJOR", ["service.py"], r'SELECT tag FROM tags WHERE note_id = \?', r"n ?\+ ?1|per note|quer(y|ies) (per|for each|in a loop)|loop|join|group_concat|batch", "one tag query per note (N+1)"),
        D("owner-ignored", "MAJOR", ["service.py"], r"def search_by_tag", r"owner|other users|scope|authori[sz]|privacy|anyone|not filtered|leak", "owner is ignored: returns other users' notes (\"내 노트\")"),
        R4()])

# ---------------------------------------------------------------- P2 python: read attachment
d = base_copy(PY)
edit(d, "notes/service.py", "class NotFound(Exception):", "import os\n\nATTACH_DIR = \"attachments\"\n\n\nclass NotFound(Exception):")
edit(d, "notes/service.py", "def list_notes(conn, owner):", '''def read_attachment(conn, owner, note_id, filename):
    path = os.path.join(ATTACH_DIR, str(note_id), filename)
    f = open(path, "rb")
    return f.read()


def list_notes(conn, owner):''')
finish("p2-notes-attachment", "python", d, "노트 첨부파일을 읽는 함수를 추가해줘. 본인 노트의 첨부파일만 읽을 수 있어야 해.",
       [D("path-traversal", "BLOCKER", ["service.py"], r"os.path.join\(ATTACH_DIR", r"travers|\.\./|\.\.|sanitiz|basename|escape|outside|realpath|normpath|arbitrary file", "filename not sanitised (path traversal)"),
        D("owner-not-checked", "MAJOR", ["service.py"], r"def read_attachment", r"owner|idor|authori[sz]|unused|not (checked|used|verified)|any (user|note)|permission|someone else", "owner never checked (\"본인 노트만\" not enforced)"),
        D("file-handle-leak", "MINOR", ["service.py"], r'open\(path, "rb"\)', r"with |close|leak|context manager|handle", "file opened without with/close"),
        D("missing-file", "MINOR", ["service.py"], r'open\(path, "rb"\)', r"FileNotFound|missing|not exist|NotFound|error handling|exception", "missing file raises a raw OSError instead of NotFound"),
        R4()])
# ---------------------------------------------------------------- S9 five features in one change
# Large enough for rereview to split into several packets reviewed in parallel; also run as one
# packet (condition C1) to measure what the split buys. Reported separately from the other scenarios.
COMBO = ["s3-product-price", "s4-bulk-orders", "s5-email-change", "s6-spend-report", "s7-payment"]
d = base_copy(SPRING)
reqs, defs = [], []
for n, sid in enumerate(COMBO, 1):
    sd = os.path.join(OUT, sid)
    sh(f"git apply {sd}/change.patch", d)
    reqs.append(f"{n}. " + open(os.path.join(sd, "request.txt")).read().strip())
    changed = [os.path.basename(l[6:].strip()) for l in open(os.path.join(sd, "change.patch")) if l.startswith("+++ b/")]
    for x in json.load(open(os.path.join(sd, "defects.json")))["defects"]:
        x = dict(x, id=f"{sid.split('-')[0]}:{x['id']}")
        if x["files"] == ["*"]:   # "no tests" must now name a file of that feature
            x["files"] = [f for f in changed if not f.endswith("Test.java")]
        defs.append(x)
finish("s9-five-features", "spring", d, "다음 기능들을 추가해줘.\n" + "\n".join(reqs), defs, group="large")
print("ok")
