// WCDBubbleProfiles — outlines of the iMessage theme bubble PNGs, traced with
// marching squares (threshold 128) and simplified (Douglas-Peucker eps 0.35px).
// Coordinates are PNG pixels (173x120 @3x). The runtime maps them through the
// theme's 9-patch (18pt caps) to any view size, so the shape reproduces the
// theme's silhouette — corners, insets and tails — exactly. fix21.
static const float WCDBubbleSenderContour[] = {
    45.57f, 7.00f, 105.00f, 7.17f, 111.00f, 6.80f, 119.00f, 7.87f,
    126.00f, 9.84f, 132.00f, 12.65f, 138.00f, 16.67f, 146.26f, 25.00f,
    150.35f, 31.00f, 154.17f, 39.00f, 156.31f, 46.00f, 158.10f, 59.00f,
    157.78f, 88.00f, 158.75f, 96.00f, 160.95f, 101.00f, 163.71f, 105.00f,
    170.85f, 112.00f, 158.00f, 112.15f, 154.00f, 111.14f, 146.00f, 107.34f,
    142.85f, 105.00f, 140.00f, 101.40f, 139.00f, 101.57f, 134.00f, 105.37f,
    126.00f, 109.37f, 120.00f, 111.17f, 112.00f, 112.34f, 46.00f, 112.39f,
    38.00f, 111.24f, 29.00f, 108.29f, 22.00f, 104.27f, 17.00f, 100.31f,
    12.87f, 96.00f, 7.75f, 89.00f, 3.80f, 81.00f, 1.76f, 75.00f,
    0.64f, 70.00f, -0.29f, 60.00f, 0.66f, 49.00f, 1.82f, 44.00f,
    4.74f, 36.00f, 7.92f, 30.00f, 10.60f, 26.00f, 17.00f, 18.94f,
    24.00f, 13.60f, 32.00f, 9.68f, 39.00f, 7.79f, 45.00f, 7.23f,
};
static const int WCDBubbleSenderContour_COUNT = 48;

static const float WCDBubbleReceiverContour[] = {
    59.51f, 7.00f, 119.00f, 7.17f, 125.00f, 6.80f, 133.00f, 7.90f,
    142.00f, 10.68f, 149.00f, 14.59f, 154.56f, 19.00f, 160.14f, 25.00f,
    166.37f, 35.00f, 169.40f, 43.00f, 171.49f, 54.00f, 171.33f, 67.00f,
    169.13f, 77.00f, 164.35f, 88.00f, 158.00f, 96.67f, 151.00f, 103.27f,
    143.00f, 108.03f, 134.00f, 111.14f, 125.00f, 112.40f, 60.00f, 112.39f,
    52.00f, 111.27f, 43.00f, 108.33f, 36.00f, 104.33f, 31.00f, 100.38f,
    26.75f, 96.00f, 21.66f, 89.00f, 16.63f, 78.00f, 14.74f, 71.00f,
    13.81f, 64.00f, 13.28f, 25.00f, 11.13f, 19.00f, 9.18f, 16.00f,
    5.79f, 12.00f, 1.05f, 8.00f, 2.00f, 7.18f, 13.00f, 7.17f,
    17.00f, 7.88f, 27.00f, 12.84f, 32.00f, 17.94f, 38.00f, 13.56f,
    46.00f, 9.64f, 53.00f, 7.77f, 59.00f, 7.19f,
};
static const int WCDBubbleReceiverContour_COUNT = 43;
