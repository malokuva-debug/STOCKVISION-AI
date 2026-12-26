# Default dataset

What comes out of the training on a PC or Google Colab ([training/README.md](../training/README.md)). Not edited by hand.

    products/<name>/{full,half,empty}   the labelled pictures and the product image
    network.onnx                        the trained network for the recorder boxes
    result.json                         how well each product is recognised

1. Train: training/README.md
2. *Actions > Deploy to Supabase* loads it into the app.
3. Super Admin > a venue > *Import default dataset*. Only drinks with 93% or better, only for this venue.

Pictures taken in the app (AI > Product library) come here with *Actions > Save pictures from the app* and are used in the next training.
