package com.ssafy.backend.cart.service;

import com.ssafy.backend.cart.domain.Cart;
import com.ssafy.backend.cart.domain.CartConnectionStatus;
import com.ssafy.backend.cart.repository.CartRepository;
import com.ssafy.backend.common.exception.ResourceNotFoundException;
import com.ssafy.backend.zone.domain.Zone;
import io.swagger.v3.oas.annotations.media.Schema;
import java.math.BigDecimal;
import java.time.LocalDateTime;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

@Service
@Transactional(readOnly = true)
public class CartService {

	private final CartRepository repository;
	// 카트가 구역 밖(통로·빈 바닥)에 있으면 구역에서 지도를 끌어올 수 없다 —
	// 그때 응답할 지도. mapId가 비면 FE가 지도 메타(MAP-01)를 조회하지 못해 화면이
	// "지도를 불러오는 중"에 갇힌다 (CartPositionTelemetryService의 폴백과 같은 이유).
	private final long fallbackMapId;

	public CartService(
		CartRepository repository,
		@Value("${mqtt.map-id:2}") long fallbackMapId
	) {
		this.repository = repository;
		this.fallbackMapId = fallbackMapId;
	}

	public Response findById(Long id) {
		return Response.from(getCart(id), fallbackMapId);
	}

	public Cart getCart(Long id) {
		return repository.findById(id)
			.orElseThrow(() -> new ResourceNotFoundException("카트", id));
	}

	@Schema(name = "CartDetail")
	public record Response(
		@Schema(requiredMode = Schema.RequiredMode.REQUIRED)
		Long id,
		@Schema(requiredMode = Schema.RequiredMode.REQUIRED)
		String name,
		@Schema(requiredMode = Schema.RequiredMode.REQUIRED)
		Status status,
		@Schema(requiredMode = Schema.RequiredMode.REQUIRED)
		boolean online,
		@Schema(requiredMode = Schema.RequiredMode.REQUIRED, nullable = true)
		Long mapId,
		@Schema(requiredMode = Schema.RequiredMode.REQUIRED, nullable = true)
		Long currentZoneId,
		@Schema(requiredMode = Schema.RequiredMode.REQUIRED, nullable = true)
		String currentZoneName,
		@Schema(requiredMode = Schema.RequiredMode.NOT_REQUIRED)
		Position position,
		@Schema(requiredMode = Schema.RequiredMode.REQUIRED, nullable = true)
		LocalDateTime lastSeenAt
	) {
		public static Response from(Cart cart, long fallbackMapId) {
			Zone currentZone = cart.getCurrentZone();
			return new Response(
				cart.getId(),
				cart.getName(),
				Status.from(cart),
				cart.getConnectionStatus() == CartConnectionStatus.ONLINE,
				currentZone == null ? fallbackMapId : currentZone.getMap().getId(),
				currentZone == null ? null : currentZone.getId(),
				currentZone == null ? null : currentZone.getName(),
				Position.from(cart.getPositionX(), cart.getPositionY()),
				cart.getLastCommunicationAt()
			);
		}
	}

	@Schema(name = "CartStatus")
	public enum Status {
		IDLE,
		MOVING,
		FOLLOWING,
		ERROR;

		private static Status from(Cart cart) {
			return switch (cart.getOperationStatus()) {
				case IDLE -> IDLE;
				case NAVIGATING -> MOVING;
				case FOLLOWING -> FOLLOWING;
				case ERROR -> ERROR;
			};
		}
	}

	@Schema(name = "CartPosition")
	public record Position(
		@Schema(requiredMode = Schema.RequiredMode.REQUIRED)
		BigDecimal x,
		@Schema(requiredMode = Schema.RequiredMode.REQUIRED)
		BigDecimal y
	) {
		private static Position from(BigDecimal x, BigDecimal y) {
			return x == null || y == null ? null : new Position(x, y);
		}
	}
}
